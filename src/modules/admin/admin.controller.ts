import { dispatchOrderStatusPush } from "../push/push.dispatch";
import { listOrderPayments } from "../payments/payment.records";
import { Request, Response } from "express";
import { createScopedSupabaseClient, supabaseAdmin } from "../../config/supabase";
import { sendError, sendSuccess } from "../../utils/response";

const resourceTables = ["services", "promos", "outlets"] as const;
type ResourceTable = (typeof resourceTables)[number];

function clientFor(req: Request) {
  if (!req.token) throw new Error("Authenticated token missing");
  return createScopedSupabaseClient(req.token);
}

async function listResource(req: Request, res: Response, table: ResourceTable) {
  try {
    const { page, limit } = req.query as unknown as { page: number; limit: number };
    const from = (page - 1) * limit;
    const { data, error } = await clientFor(req).from(table).select("*")
      .order("created_at", { ascending: false }).range(from, from + limit - 1);
    if (error) throw error;
    if (table === "promos") {
      const { data: totals, error: usageError } = await clientFor(req).rpc("promo_usage_totals");
      if (usageError) throw usageError;
      const usage = new Map<string, number>((totals ?? []).map(
        (row: { promo_id: string; used: number }) => [row.promo_id, Number(row.used)],
      ));
      const promos = (data ?? []).map((promo) => {
        const used = usage.get(promo.id) ?? 0;
        return { ...promo, used_uses: used,
          remaining_uses: promo.max_uses == null ? null : Math.max(0, promo.max_uses - used) };
      });
      sendSuccess(res, "Data berhasil diambil.", promos, 200, { page, limit });
      return;
    }
    sendSuccess(res, "Data berhasil diambil.", data ?? [], 200, { page, limit });
  } catch {
    sendError(res, "Gagal mengambil data.", 500);
  }
}

async function insertResource(req: Request, res: Response, table: ResourceTable) {
  try {
    const { data, error } = await clientFor(req).from(table).insert(req.body).select("*").single();
    if (error) throw error;
    sendSuccess(res, "Data berhasil dibuat.", data, 201);
  } catch {
    sendError(res, "Gagal membuat data. Periksa duplikasi atau validasi database.", 400);
  }
}

async function patchResource(req: Request, res: Response, table: ResourceTable) {
  try {
    const { data, error } = await clientFor(req).from(table).update(req.body).eq("id", req.params.id).select("*").maybeSingle();
    if (error) throw error;
    if (!data) {
      sendError(res, "Data tidak ditemukan.", 404);
      return;
    }
    sendSuccess(res, "Data berhasil diperbarui.", data);
  } catch {
    sendError(res, "Gagal memperbarui data.", 400);
  }
}

export const listServices = (q: Request, s: Response) => listResource(q, s, "services");
export const createService = (q: Request, s: Response) => insertResource(q, s, "services");
export const updateService = (q: Request, s: Response) => patchResource(q, s, "services");
export const listPromos = (q: Request, s: Response) => listResource(q, s, "promos");
export const createPromo = (q: Request, s: Response) => insertResource(q, s, "promos");
export const updatePromo = (q: Request, s: Response) => patchResource(q, s, "promos");
export const listOutlets = (q: Request, s: Response) => listResource(q, s, "outlets");
export const createOutlet = (q: Request, s: Response) => insertResource(q, s, "outlets");
export const updateOutlet = (q: Request, s: Response) => patchResource(q, s, "outlets");

export async function listOrders(req: Request, res: Response) {
  try {
    const { page, limit, status } = req.query as unknown as { page: number; limit: number; status?: string };
    const from = (page - 1) * limit;
    let query = clientFor(req).from("orders").select("id,order_number,status,total_price,payment_method,payment_status,price_breakdown,pickup_address,pickup_date,pickup_slot,created_at,items:order_items(id,quantity,subtotal,service:services(name,unit))")
      .order("created_at", { ascending: false }).range(from, from + limit - 1);
    if (status) query = query.eq("status", status);
    const { data, error } = await query;
    if (error) throw error;
    sendSuccess(res, "Pesanan berhasil diambil.", data ?? [], 200, { page, limit });
  } catch {
    sendError(res, "Gagal mengambil pesanan.", 500);
  }
}

export async function changeOrderStatus(req: Request, res: Response) {
  try {
    const client = clientFor(req);
    const { status, reason } = req.body as { status: string; reason?: string };
    const { data, error } = await client.rpc("admin_change_order_status", {
      p_order_id: req.params.id,
      p_to_status: status,
      p_reason: reason?.trim() || null,
    });
    if (error) {
      if (error.message.includes("not found")) {
        sendError(res, "Pesanan tidak ditemukan.", 404);
        return;
      }
      if (error.message.includes("transition")) {
        sendError(res, "Perpindahan status pesanan tidak diizinkan.", 409);
        return;
      }
      throw error;
    }
    const updatedOrder = Array.isArray(data) ? data[0] : data;
    if (updatedOrder?.id && updatedOrder?.status) {
      try {
        await dispatchOrderStatusPush(
          updatedOrder.id,
          updatedOrder.status,
          updatedOrder.user_id && updatedOrder.order_number
            ? {
                client,
                order: {
                  id: updatedOrder.id,
                  user_id: updatedOrder.user_id,
                  order_number: updatedOrder.order_number,
                  status: updatedOrder.status,
                },
              }
            : undefined,
        );
      } catch (pushError) {
        console.error("[Push] Pengiriman langsung gagal, antrean menunggu percobaan ulang.", pushError);
      }
    }
    sendSuccess(res, "Status pesanan berhasil diperbarui.", updatedOrder);
  } catch {
    sendError(res, "Gagal memperbarui status pesanan.", 500);
  }
}

export async function listOrderStatusHistory(req: Request, res: Response) {
  try {
    const { data, error } = await clientFor(req).from("order_status_history").select("*")
      .eq("order_id", req.params.id).order("created_at", { ascending: true });
    if (error) throw error;
    sendSuccess(res, "Riwayat status pesanan berhasil diambil.", data ?? []);
  } catch {
    sendError(res, "Gagal mengambil riwayat status pesanan.", 500);
  }
}

export async function listReviews(req: Request, res: Response) {
  try {
    const { page, limit } = req.query as unknown as { page: number; limit: number };
    const from = (page - 1) * limit;
    const { data, error } = await clientFor(req).from("reviews").select("id,rating,comment,user_display_name,is_published,created_at")
      .order("created_at", { ascending: false }).range(from, from + limit - 1);
    if (error) throw error;
    sendSuccess(res, "Ulasan berhasil diambil.", data ?? [], 200, { page, limit });
  } catch {
    sendError(res, "Gagal mengambil ulasan.", 500);
  }
}

export async function setReviewVisibility(req: Request, res: Response) {
  try {
    const { data, error } = await clientFor(req).from("reviews").update(req.body).eq("id", req.params.id).select("id,is_published,updated_at").maybeSingle();
    if (error) throw error;
    if (!data) {
      sendError(res, "Ulasan tidak ditemukan.", 404);
      return;
    }
    sendSuccess(res, "Visibilitas ulasan diperbarui.", data);
  } catch {
    sendError(res, "Gagal memperbarui visibilitas ulasan.", 500);
  }
}

export async function confirmOrderPayment(req: Request, res: Response) {
  if (!supabaseAdmin) {
    sendError(res, "Layanan pencatatan pembayaran belum tersedia.", 503);
    return;
  }
  try {
    const { data, error } = await supabaseAdmin.from("orders")
      .update({ payment_status: "paid", payment_method: req.body.payment_method,
        payment_paid_at: new Date().toISOString() })
      .eq("id", req.params.id).neq("status", "cancelled").eq("payment_status", "unpaid")
      .select("id,order_number,payment_method,payment_status,payment_paid_at").maybeSingle();
    if (error) throw error;
    if (!data) {
      sendError(res, "Pesanan tidak ditemukan atau pembayaran sudah dicatat.", 409);
      return;
    }
    sendSuccess(res, "Pembayaran berhasil dicatat.", data);
  } catch {
    sendError(res, "Pembayaran belum dapat dicatat.", 500);
  }
}

export async function listOrderPaymentRecords(req: Request, res: Response) {
  try {
    const records = await listOrderPayments(clientFor(req), req.params.id);
    sendSuccess(res, "Riwayat pembayaran berhasil diambil.", records);
  } catch {
    sendError(res, "Riwayat pembayaran belum tersedia.", 500);
  }
}
