import { SupabaseClient } from "@supabase/supabase-js";
import {
  canChangePaymentStatus,
  type PaymentMethod,
  type PaymentStatus,
} from "./payment.lifecycle";

export async function listOrderPayments(
  client: SupabaseClient,
  orderId: string,
) {
  const { data, error } = await client
    .from("payment_records")
    .select("*")
    .eq("order_id", orderId)
    .order("created_at", { ascending: false });
  if (error) throw error;
  return data ?? [];
}

export async function recordPaymentAttempt(
  client: SupabaseClient,
  input: {
    orderId: string;
    method: PaymentMethod;
    amount: number;
    reference?: string;
  },
) {
  const { data, error } = await client
    .from("payment_records")
    .insert({
      order_id: input.orderId,
      method: input.method,
      amount: input.amount,
      provider_reference: input.reference ?? null,
      status: "pending",
    })
    .select("*")
    .single();
  if (error) throw error;
  return data;
}

export async function updatePaymentRecord(
  client: SupabaseClient,
  id: string,
  from: PaymentStatus,
  to: PaymentStatus,
) {
  if (!canChangePaymentStatus(from, to))
    throw new Error("Perubahan status pembayaran tidak diizinkan.");
  const now = new Date().toISOString();
  const { data, error } = await client
    .from("payment_records")
    .update({
      status: to,
      updated_at: now,
      ...(to === "paid" ? { paid_at: now } : {}),
    })
    .eq("id", id)
    .eq("status", from)
    .select("*")
    .maybeSingle();
  if (error) throw error;
  if (!data)
    throw new Error(
      "Status pembayaran sudah berubah atau catatan tidak ditemukan.",
    );
  return data;
}
