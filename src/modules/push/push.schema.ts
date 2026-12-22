import { z } from "zod";

const expoPushToken = z.string().regex(/^Expo(nent)?PushToken\[[^\]]+\]$/, "Token Expo Push tidak valid.");
export const registerPushTokenSchema = z.object({
  expo_push_token: expoPushToken,
  platform: z.enum(["ios", "android"]),
});
export const unregisterPushTokenSchema = z.object({ expo_push_token: expoPushToken });
