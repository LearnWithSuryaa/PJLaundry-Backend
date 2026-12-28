import type { Request, Response } from "express";
import { createScopedSupabaseClient } from "../../config/supabase";
import { sendError, sendSuccess } from "../../utils/response";

export async function registerPushToken(req: Request, res: Response): Promise<void> {
  if (!req.user || !req.token) {
    sendError(res, "Otentikasi diperlukan.", 401);
    return;
  }
  try {
    const { expo_push_token, platform } = req.body as { expo_push_token: string; platform: "ios" | "android" };
    const client = createScopedSupabaseClient(req.token);
    const { error } = await client.rpc("register_push_token", {
      p_expo_push_token: expo_push_token,
      p_platform: platform,
    });
    if (error) throw error;
    sendSuccess(res, "Token notifikasi berhasil didaftarkan.", null);
  } catch (err) {
    console.error("[Push] registerPushToken error:", err);
    sendError(res, "Token notifikasi gagal didaftarkan.", 500);
  }
}

export async function unregisterPushToken(req: Request, res: Response): Promise<void> {
  if (!req.user || !req.token) {
    sendError(res, "Otentikasi diperlukan.", 401);
    return;
  }
  try {
    const { expo_push_token } = req.body as { expo_push_token: string };
    const { error } = await createScopedSupabaseClient(req.token)
      .from("push_tokens")
      .delete()
      .eq("user_id", req.user.id)
      .eq("expo_push_token", expo_push_token);
    if (error) throw error;
    sendSuccess(res, "Token notifikasi berhasil dihapus.", null);
  } catch (err) {
    console.error("[Push] unregisterPushToken error:", err);
    sendError(res, "Token notifikasi gagal dihapus.", 500);
  }
}
