import { supabaseAdmin } from "../config/supabase";
import { sendOrderStatusPush } from "../modules/push/push.service";

async function deliverPendingPushes() {
  if (!supabaseAdmin)
    throw new Error(
      "Worker memerlukan koneksi database untuk tugas terjadwal.",
    );
  const client = supabaseAdmin;
  const { data: jobs, error } = await client.rpc("claim_order_pushes");
  if (error) throw error;
  for (const job of jobs ?? []) {
    try {
      await sendOrderStatusPush(client, {
        id: job.order_id,
        user_id: job.user_id,
        order_number: job.order_number,
        status: job.status,
      });
      const { error: updateError } = await client
        .from("order_push_outbox")
        .update({
          completed_at: new Date().toISOString(),
          lease_until: null,
          last_error: null,
        })
        .eq("id", job.id);
      if (updateError) throw updateError;
    } catch (failure) {
      const message =
        failure instanceof Error ? failure.message : "Pengiriman gagal";
      const delay = Math.min(3600, 30 * 2 ** Number(job.attempts));
      const { error: updateError } = await client
        .from("order_push_outbox")
        .update({
          lease_until: null,
          last_error: message.slice(0, 500),
          available_at: new Date(Date.now() + delay * 1000).toISOString(),
        })
        .eq("id", job.id);
      if (updateError)
        console.error("[Push worker] Gagal mencatat percobaan", updateError);
    }
  }
}

deliverPendingPushes().catch((error: unknown) => {
  console.error("[Push worker]", error);
  process.exitCode = 1;
});
