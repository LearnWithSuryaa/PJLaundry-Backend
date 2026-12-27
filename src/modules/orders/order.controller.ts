import { Request, Response } from "express";
import { createScopedSupabaseClient, supabaseAdmin } from "../../config/supabase";
import { sendError, sendSuccess } from "../../utils/response";
import { CreateOrderBody, GetMyOrdersQuery, QuoteOrderBody } from "./order.schema";
import {
  createOrder,
  quoteOrder,
  fetchUserOrderById,
  fetchUserOrders,
} from "./order.service";

export async function handleQuoteOrder(req: Request, res: Response): Promise<void> {
  try {
    if (!req.user || !req.token) {
      sendError(res, "Silakan masuk untuk memeriksa promo.", 401);
      return;
    }
    const { breakdown } = await quoteOrder(req.body as QuoteOrderBody, req.user.id, req.token);
    sendSuccess(res, "Estimasi harga berhasil dihitung.", breakdown);
  } catch (err) {
    sendError(res, err instanceof Error ? err.message : "Estimasi tidak tersedia.", 400);
  }
}

export async function handleCreateOrder(
  req: Request,
  res: Response
): Promise<void> {
  if (!req.user || !req.token) {
    sendError(res, "Otentikasi diperlukan untuk membuat pesanan.", 401);
    return;
  }

  try {
    const payload = req.body as CreateOrderBody;
    const order = await createOrder(req.token, req.user.id, payload);

    sendSuccess(res, "Pesanan berhasil dibuat.", order, 201);
  } catch (err) {
    const message =
      err instanceof Error ? err.message : "Gagal memproses pembuatan pesanan";
    sendError(res, message, 400);
  }
}

export async function handleGetMyOrders(
  req: Request,
  res: Response
): Promise<void> {
  if (!req.user || !req.token) {
    sendError(res, "Otentikasi diperlukan.", 401);
    return;
  }

  try {
    const query = req.query as unknown as GetMyOrdersQuery;
    const { data, total } = await fetchUserOrders(
      req.token,
      req.user.id,
      query
    );

    const totalPages = Math.ceil(total / query.limit);

    sendSuccess(res, "Riwayat pesanan berhasil diambil.", data, 200, {
      total,
      page: query.page,
      limit: query.limit,
      totalPages,
    });
  } catch (err) {
    const message =
      err instanceof Error ? err.message : "Gagal mengambil riwayat pesanan";
    sendError(res, message, 500);
  }
}

export async function handleGetOrderDetail(
  req: Request,
  res: Response
): Promise<void> {
  if (!req.user || !req.token) {
    sendError(res, "Otentikasi diperlukan.", 401);
    return;
  }

  try {
    const { id } = req.params;
    const order = await fetchUserOrderById(req.token, req.user.id, id);

    if (!order) {
      sendError(
        res,
        `Pesanan tidak ditemukan atau Anda tidak memiliki akses ke pesanan ini.`,
        404
      );
      return;
    }

    sendSuccess(res, "Detail pesanan berhasil diambil.", order);
  } catch (err) {
    const message =
      err instanceof Error ? err.message : "Gagal mengambil detail pesanan";
    sendError(res, message, 500);
  }
}

export async function handleCancelOrder(req: Request, res: Response): Promise<void> {
  if (!req.user || !req.token) {
    sendError(res, "Silakan masuk kembali.", 401);
    return;
  }
  try {
    const { data: rpcData, error: rpcError } = await createScopedSupabaseClient(req.token)
      .rpc("customer_cancel_order", { p_order_id: req.params.id });
    if (!rpcError) {
      const cancelled = Array.isArray(rpcData) ? rpcData[0] : rpcData;
      if (!cancelled || !cancelled.id) {
        sendError(res, "Pesanan tidak dapat dibatalkan. Hubungi layanan pelanggan.", 409);
        return;
      }
      sendSuccess(res, "Pesanan berhasil dibatalkan.", cancelled);
      return;
    }
    if (rpcError.message.includes("cannot be cancelled")) {
      sendError(res, "Pesanan tidak dapat dibatalkan. Hubungi layanan pelanggan.", 409);
      return;
    }
    if (!supabaseAdmin) {
      sendError(res, "Pembatalan sementara tidak tersedia.", 503);
      return;
    }
    const { data, error } = await supabaseAdmin.from("orders")
      .update({ status: "cancelled", customer_cancelled_at: new Date().toISOString() })
      .eq("id", req.params.id).eq("user_id", req.user.id)
      .in("status", ["pending", "confirmed"]).eq("payment_status", "unpaid")
      .select("*").maybeSingle();
    if (error) throw error;
    if (!data) {
      sendError(res, "Pesanan tidak dapat dibatalkan. Hubungi layanan pelanggan.", 409);
      return;
    }
    sendSuccess(res, "Pesanan berhasil dibatalkan.", data);
  } catch {
    sendError(res, "Pembatalan belum dapat diproses.", 500);
  }
}

export async function handleResolveCheckout(req: Request, res: Response): Promise<void> {
  if (!req.user || !req.token) {
    sendError(res, "Silakan masuk kembali.", 401);
    return;
  }
  try {
    const { data, error } = await createScopedSupabaseClient(req.token)
      .rpc("resolve_checkout_request", { p_request_key: req.params.key });
    if (error) throw error;
    const rawOrder = Array.isArray(data) ? data[0] : data;
    const resolvedOrder =
      rawOrder && typeof rawOrder === "object" && "id" in rawOrder && rawOrder.id
        ? rawOrder
        : null;
    sendSuccess(
      res,
      resolvedOrder ? "Pesanan ditemukan." : "Permintaan ditutup.",
      { order: resolvedOrder }
    );
  } catch {
    sendError(res, "Status checkout belum dapat dipastikan.", 503);
  }
}
