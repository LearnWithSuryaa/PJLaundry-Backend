import type { SupabaseClient } from "@supabase/supabase-js";
import { env } from "../../config/env";

const EXPO_PUSH_URL = "https://exp.host/--/api/v2/push/send";
const STATUS_LABELS: Record<string, string> = {
  pending: "Menunggu",
  confirmed: "Dikonfirmasi",
  pickup_scheduled: "Penjemputan dijadwalkan",
  processing: "Sedang diproses",
  completed: "Selesai",
  cancelled: "Dibatalkan",
};

type OrderForPush = {
  id: string;
  user_id: string;
  order_number: string;
  status: string;
};

type PushTicket = { status?: string; message?: string; details?: { error?: string } };

export async function sendOrderStatusPush(
  client: SupabaseClient,
  order: OrderForPush,
): Promise<void> {
  const { data: devices, error } = await client
    .from("push_tokens")
    .select("expo_push_token")
    .eq("user_id", order.user_id);
  if (error) throw error;
  if (!devices?.length) {
    console.warn(`[Push] Tidak ada push token tersimpan untuk user_id=${order.user_id} (order #${order.order_number}).`);
    return;
  }

  const statusLabel = STATUS_LABELS[order.status] ?? order.status;
  const headers: Record<string, string> = { "Content-Type": "application/json" };
  if (env.EXPO_PUSH_ACCESS_TOKEN) {
    headers.Authorization = `Bearer ${env.EXPO_PUSH_ACCESS_TOKEN}`;
  }

  for (let index = 0; index < devices.length; index += 100) {
    const batch = devices.slice(index, index + 100);
    const response = await fetch(EXPO_PUSH_URL, {
      method: "POST",
      headers,
      body: JSON.stringify(batch.map(({ expo_push_token }) => ({
        to: expo_push_token,
        title: "Status Pesanan Diperbarui",
        body: `Pesanan #${order.order_number} sekarang: ${statusLabel}.`,
        sound: "default",
        channelId: "order-updates",
        data: {
          screen: "/order/tracking",
          orderId: order.id,
          orderNumber: order.order_number,
          status: order.status,
        },
      }))),
    });
    if (!response.ok) {
      const errorBody = await response.text().catch(() => "");
      throw new Error(`Expo Push API HTTP ${response.status}: ${errorBody.slice(0, 300)}`);
    }
    const result = (await response.json()) as { data?: PushTicket[] };
    const failures = result.data?.filter((ticket) => ticket.status === "error") ?? [];
    if (failures.length) {
      const details = failures
        .map((t) => `${t.details?.error ?? "UnknownError"}: ${t.message ?? "no message"}`)
        .join("; ");
      throw new Error(`Expo menolak ${failures.length} notifikasi: ${details}`);
    }
  }
}
