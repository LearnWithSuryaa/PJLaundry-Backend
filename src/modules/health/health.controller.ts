import { Request, Response } from "express";
import { supabasePublic } from "../../config/supabase";
import { sendSuccess } from "../../utils/response";

export async function getHealthStatus(req: Request, res: Response): Promise<void> {
  const startTime = Date.now();
  let dbStatus = "unknown";

  try {
    // Light ping to Supabase by checking version/public table or auth settings
    const { error } = await supabasePublic.from("services").select("id").limit(1);
    if (error) {
      console.error("[Health] Supabase health query failed:", error.message);
      dbStatus = "unavailable";
    } else {
      dbStatus = "connected";
    }
  } catch (err) {
    console.error("[Health] Supabase health query failed:", err);
    dbStatus = "unavailable";
  }

  const responseTimeMs = Date.now() - startTime;

  sendSuccess(res, "PJLaundry Backend Service is healthy", {
    status: "ok",
    service: "PJLaundry REST API",
    version: "1.0.0",
    uptimeSeconds: Math.floor(process.uptime()),
    timestamp: new Date().toISOString(),
    database: {
      status: dbStatus,
      latencyMs: responseTimeMs,
    },
  });
}


export async function getReadiness(req: Request, res: Response): Promise<void> {
  try {
    const { error } = await supabasePublic.from("services").select("id").limit(1);
    if (error) throw error;
    sendSuccess(res, "Layanan siap.", { status: "ready" });
  } catch {
    res.status(503).json({ success: false, message: "Database belum tersedia.", data: null });
  }
}
