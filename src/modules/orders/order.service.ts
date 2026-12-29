import { randomUUID } from "node:crypto";
import { isDeepStrictEqual } from "node:util";
import { createScopedSupabaseClient, supabasePublic } from "../../config/supabase";
import { OrderItemRow, OrderRow, ServiceRow } from "../../types/database.types";
import { CreateOrderBody, GetMyOrdersQuery, QuoteOrderBody } from "./order.schema";

export interface PriceBreakdown {
  service_subtotal: number;
  express_fee: number;
  detergent_fee: number;
  delivery_fee: number;
  distance_km?: number | null;
  discount: number;
  total: number;
}

export interface OrderWithItems extends OrderRow {
  price_breakdown?: PriceBreakdown | null;
  payment_method?: string | null;
  payment_status?: string;
  items: Array<OrderItemRow & {
    service?: Pick<ServiceRow, "name" | "unit" | "category">;
  }>;
}

const detergentFees = { regular: 0, lavender: 3000, sensitive: 5000, extra: 4000 };
const speedExtraFees = { regular: 0, fast: 3000, super_fast: 7000 } as const;
const slotCutoffs = { pagi: 10, siang: 14, sore: 17 };
const FREE_DELIVERY_RADIUS_KM = 5;
const DELIVERY_FEE_PER_EXTRA_KM = 2000;

function calculateDistanceKm(
  from: { latitude: number; longitude: number },
  to: { latitude: number; longitude: number },
): number {
  const toRad = (deg: number) => (deg * Math.PI) / 180;
  const earthRadiusKm = 6371;
  const dLat = toRad(to.latitude - from.latitude);
  const dLon = toRad(to.longitude - from.longitude);
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(toRad(from.latitude)) *
      Math.cos(toRad(to.latitude)) *
      Math.sin(dLon / 2) *
      Math.sin(dLon / 2);
  return earthRadiusKm * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

export function calculateDeliveryFee(distanceKm: number | null): number {
  if (distanceKm === null || !Number.isFinite(distanceKm) || distanceKm <= FREE_DELIVERY_RADIUS_KM) {
    return 0;
  }
  return Math.ceil(distanceKm - FREE_DELIVERY_RADIUS_KM) * DELIVERY_FEE_PER_EXTRA_KM;
}

function jakartaClock() {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Jakarta", year: "numeric", month: "2-digit",
    day: "2-digit", hour: "2-digit", hourCycle: "h23",
  }).formatToParts(new Date());
  const part = (name: string) => parts.find((p) => p.type === name)?.value ?? "";
  return { date: `${part("year")}-${part("month")}-${part("day")}`, hour: Number(part("hour")) };
}

function validatePickup(payload: QuoteOrderBody) {
  const parsed = new Date(`${payload.pickup_date}T00:00:00Z`);
  if (Number.isNaN(parsed.getTime()) || parsed.toISOString().slice(0, 10) !== payload.pickup_date)
    throw new Error("Tanggal penjemputan tidak valid.");
  const now = jakartaClock();
  if (payload.pickup_date < now.date ||
      (payload.pickup_date === now.date && now.hour >= slotCutoffs[payload.pickup_slot]))
    throw new Error("Slot penjemputan sudah lewat. Pilih jadwal lain.");
}

export async function quoteOrder(payload: QuoteOrderBody, userId: string, token: string) {
  validatePickup(payload);
  const { data: outlet, error: outletError } = await supabasePublic.from("outlets")
    .select("id, latitude, longitude").eq("id", payload.outlet_id).eq("is_active", true).maybeSingle();
  if (outletError || !outlet) throw new Error("Outlet tidak tersedia.");

  let serviceSubtotal = 0;
  let expressFee = 0;
  const pricedServices: Array<{ category: string; express: boolean; subtotal: number }> = [];
  const items: Array<{ service_id: string; quantity: number; unit_price: number; subtotal: number; notes?: string }> = [];
  const resolvedSpeed =
    payload.speed_option ?? (payload.express_upgrade ? "super_fast" : "regular");

  for (const item of payload.items) {
    const { data: service, error } = await supabasePublic.from("services").select("*")
      .eq("id", item.service_id).eq("is_active", true).maybeSingle();
    if (error || !service) throw new Error("Layanan tidak tersedia.");
    if (item.quantity < service.min_order || item.quantity > service.max_order)
      throw new Error(`Jumlah layanan ${service.name} harus antara ${service.min_order} dan ${service.max_order}.`);
    const subtotal = Number(service.price) * item.quantity;
    serviceSubtotal += subtotal;
    const extraPerUnit = service.is_express
      ? resolvedSpeed === "super_fast"
        ? speedExtraFees.super_fast - speedExtraFees.fast
        : 0
      : speedExtraFees[resolvedSpeed];
    const itemSpeedFee = extraPerUnit * item.quantity;
    const isExpressEffective = Boolean(service.is_express || resolvedSpeed !== "regular");
    pricedServices.push({
      category: service.category,
      express: isExpressEffective,
      subtotal: subtotal + itemSpeedFee,
    });
    expressFee += itemSpeedFee;
    items.push({ service_id: item.service_id, quantity: item.quantity,
      unit_price: Number(service.price), subtotal, notes: item.notes });
  }
  const subtotalWithExpress = serviceSubtotal + expressFee;
  const hasPickupCoords =
    typeof payload.pickup_latitude === "number" &&
    typeof payload.pickup_longitude === "number";
  const outletLat = outlet.latitude != null ? Number(outlet.latitude) : null;
  const outletLng = outlet.longitude != null ? Number(outlet.longitude) : null;
  const distanceKm =
    hasPickupCoords &&
    outletLat !== null &&
    outletLng !== null &&
    Number.isFinite(outletLat) &&
    Number.isFinite(outletLng)
      ? Number(
          calculateDistanceKm(
            { latitude: payload.pickup_latitude!, longitude: payload.pickup_longitude! },
            { latitude: outletLat, longitude: outletLng },
          ).toFixed(2),
        )
      : null;
  const deliveryFee = calculateDeliveryFee(distanceKm);
  const detergentFee = detergentFees[payload.detergent_id];
  let discount = 0;
  if (payload.promo_code?.trim()) {
    const now = new Date().toISOString();
    const { data: promo, error } = await supabasePublic.from("promos").select("*")
      .eq("code", payload.promo_code.trim().toUpperCase()).eq("is_active", true)
      .lte("start_date", now).gte("end_date", now).maybeSingle();
    if (error) throw new Error("Promo tidak dapat diperiksa.");
    if (!promo) throw new Error("Kode promo tidak aktif atau sudah kedaluwarsa.");
    if (promo.max_uses != null || promo.max_uses_per_user != null) {
      const usageClient = createScopedSupabaseClient(token);
      const [totalsResult, customer] = await Promise.all([
        promo.max_uses != null
          ? supabasePublic.rpc("promo_usage_totals")
          : Promise.resolve({ data: null, error: null }),
        promo.max_uses_per_user != null
          ? usageClient
              .from("promo_redemptions")
              .select("id", { count: "exact", head: true })
              .eq("promo_id", promo.id)
              .eq("user_id", userId)
              .is("released_at", null)
          : Promise.resolve({ count: 0, error: null }),
      ]);
      if (totalsResult.error || customer.error)
        throw new Error("Kuota promo tidak dapat diperiksa.");
      const totalUsed = Number(
        (totalsResult.data as Array<{ promo_id: string; used: number }> | null)
          ?.find((row) => row.promo_id === promo.id)?.used ?? 0,
      );
      if (promo.max_uses != null && totalUsed >= promo.max_uses)
        throw new Error("Kuota promo sudah habis.");
      if (promo.max_uses_per_user != null && (customer.count ?? 0) >= promo.max_uses_per_user)
        throw new Error("Kuota promo untuk pelanggan ini sudah habis.");
    }
    if (promo.first_order_only) {
      const { count, error: historyError } = await createScopedSupabaseClient(token)
        .from("orders").select("id", { count: "exact", head: true })
        .eq("user_id", userId).neq("status", "cancelled");
      if (historyError) throw new Error("Riwayat pelanggan tidak dapat diperiksa.");
      if ((count ?? 0) > 0) throw new Error("Promo ini hanya berlaku untuk pesanan pertama.");
    }
    const eligibleSubtotal = pricedServices.filter((service) =>
      (!promo.express_only || service.express) &&
      (!promo.eligible_categories?.length || promo.eligible_categories.includes(service.category))
    ).reduce((sum, service) => sum + service.subtotal, 0);
    if (eligibleSubtotal <= 0) throw new Error("Layanan yang dipilih tidak memenuhi syarat promo.");
    if (eligibleSubtotal < Number(promo.min_order_amount))
      throw new Error(`Minimum subtotal layanan yang memenuhi syarat promo adalah Rp ${Number(promo.min_order_amount).toLocaleString("id-ID")}.`);
    const raw = promo.discount_type === "percentage"
      ? Math.round(eligibleSubtotal * Number(promo.discount_value) / 100)
      : Number(promo.discount_value);
    discount = Math.max(0, Math.min(eligibleSubtotal, raw,
      Number(promo.max_discount) > 0 ? Number(promo.max_discount) : Infinity));
  }
  const breakdown: PriceBreakdown = {
    service_subtotal: serviceSubtotal, express_fee: expressFee,
    detergent_fee: detergentFee, delivery_fee: deliveryFee,
    distance_km: distanceKm, discount,
    total: subtotalWithExpress + detergentFee + deliveryFee - discount,
  };
  return { breakdown, items };
}

export async function createOrder(
  token: string, userId: string, payload: CreateOrderBody
): Promise<OrderWithItems> {
  const client = createScopedSupabaseClient(token);
  const { request_key, expected_total, ...requestData } = payload;
  const storedRequest = { ...requestData, expected_total };
  const findPrevious = async (): Promise<OrderWithItems | null> => {
    const { data: previous, error: lookupError } = await client.from("orders").select("*")
      .eq("user_id", userId).eq("request_key", request_key).maybeSingle();
    if (lookupError) throw new Error("Riwayat permintaan tidak dapat diperiksa.");
    if (!previous) return null;
    if (!isDeepStrictEqual(previous.request_data, storedRequest))
      throw new Error("Permintaan ini sudah digunakan untuk pesanan lain.");
    const { data: items } = await client.from("order_items")
      .select("*, service:services(name, unit, category)").eq("order_id", previous.id);
    return { ...previous, items: items ?? [] } as OrderWithItems;
  };
  const previous = await findPrevious();
  if (previous) return previous;
  let quoted: Awaited<ReturnType<typeof quoteOrder>>;
  try {
    quoted = await quoteOrder(requestData, userId, token);
  } catch (error) {
    // A concurrent retry may have committed while the quote was being checked.
    const committed = await findPrevious();
    if (committed) return committed;
    throw error;
  }
  const { breakdown, items } = quoted;
  if (breakdown.total !== expected_total)
    throw new Error("Harga berubah. Muat ulang ringkasan sebelum mengonfirmasi.");
  const { data: order, error } = await client.rpc("create_checkout_order", {
    p_request_key: request_key, p_request_data: storedRequest,
    p_order_number: `PJL-${randomUUID().replace(/-/g, "").slice(0, 20).toUpperCase()}`,
    p_outlet_id: payload.outlet_id, p_total_price: breakdown.total,
    p_pickup_address: payload.pickup_address, p_pickup_date: payload.pickup_date,
    p_pickup_slot: payload.pickup_slot, p_order_notes: payload.order_notes ?? null,
    p_items: items, p_breakdown: breakdown, p_payment_method: payload.payment_method,
  });
  if (error || !order) throw new Error(error?.message || "Gagal membuat pesanan.");
  // The order is already committed. A detail lookup failure must not report creation failure.
  const { data: details } = await client.from("order_items")
    .select("*, service:services(name, unit, category)").eq("order_id", order.id);
  return { ...order, items: details ?? [] } as OrderWithItems;
}

export async function fetchUserOrders(
  token: string,
  userId: string,
  query: GetMyOrdersQuery
): Promise<{ data: OrderWithItems[]; total: number }> {
  const client = createScopedSupabaseClient(token);
  const { status, page, limit } = query;
  const from = (page - 1) * limit;
  const to = from + limit - 1;

  let dbQuery = client
    .from("orders")
    .select("*, items:order_items(*, service:services(name, unit, category))", {
      count: "exact",
    })
    .eq("user_id", userId)
    .order("created_at", { ascending: false })
    .range(from, to);

  if (status && status !== "all") {
    dbQuery = dbQuery.eq("status", status);
  }

  const { data, count, error } = await dbQuery;

  if (error) {
    throw new Error(error.message);
  }

  return {
    data: (data as OrderWithItems[]) || [],
    total: count ?? (data?.length || 0),
  };
}

export async function fetchUserOrderById(
  token: string,
  userId: string,
  orderId: string
): Promise<OrderWithItems | null> {
  const client = createScopedSupabaseClient(token);

  const { data, error } = await client
    .from("orders")
    .select("*, items:order_items(*, service:services(name, unit, category))")
    .eq("id", orderId)
    .eq("user_id", userId)
    .single();

  if (error || !data) {
    return null;
  }

  return data as OrderWithItems;
}
