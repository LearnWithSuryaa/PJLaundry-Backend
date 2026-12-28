import type { SupabaseClient } from "@supabase/supabase-js";
import { supabaseAdmin } from "../../config/supabase";
import { sendOrderStatusPush } from "./push.service";

type OrderPushPayload = {
  id: string;
  user_id: string;
  order_number: string;
  status: string;
};

export async function dispatchOrderStatusPush(
  orderId: string,
  status: string,
  fallback?: { client: SupabaseClient; order: OrderPushPayload },
): Promise<void> {
  if (!supabaseAdmin) {
    if (fallback) {
      await sendOrderStatusPush(fallback.client, fallback.order);
    }
    return;
  }

  const client = supabaseAdmin;
  const now = new Date().toISOString();
  const lease = new Date(Date.now() + 5 * 60_000).toISOString();

  const { data: candidate, error: findError } = await client
    .from("order_push_outbox")
    .select("*")
    .eq("order_id", orderId)
    .eq("status", status)
    .is("completed_at", null)
    .or(`lease_until.is.null,lease_until.lt.${now}`)
    .order("created_at", { ascending: false })
    .limit(1)
    .maybeSingle();

  if (findError) throw findError;
  if (!candidate) {
    if (fallback) {
      await sendOrderStatusPush(client, fallback.order);
    }
    return;
  }

  const { data: job, error: leaseError } = await client
    .from("order_push_outbox")
    .update({ lease_until: lease, attempts: Number(candidate.attempts ?? 0) + 1 })
    .eq("id", candidate.id)
    .is("completed_at", null)
    .select("*")
    .maybeSingle();

  if (leaseError) throw leaseError;
  if (!job) return;

  try {
    await sendOrderStatusPush(client, {
      id: job.order_id,
      user_id: job.user_id,
      order_number: job.order_number,
      status: job.status,
    });
    const { error: completionError } = await client
      .from("order_push_outbox")
      .update({
        completed_at: new Date().toISOString(),
        lease_until: null,
        last_error: null,
      })
      .eq("id", job.id)
      .eq("lease_until", lease);
    if (completionError) throw completionError;
  } catch (failure) {
    const message = failure instanceof Error ? failure.message : "Pengiriman gagal";
    await client
      .from("order_push_outbox")
      .update({
        lease_until: null,
        last_error: message.slice(0, 500),
        available_at: new Date(Date.now() + 60_000).toISOString(),
      })
      .eq("id", job.id)
      .eq("lease_until", lease);
    throw failure;
  }
}
