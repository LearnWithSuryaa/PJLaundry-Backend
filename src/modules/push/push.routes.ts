import { Router } from "express";
import { requireAuth } from "../../middleware/auth.middleware";
import { validate } from "../../middleware/validate.middleware";
import { registerPushToken, unregisterPushToken } from "./push.controller";
import { registerPushTokenSchema, unregisterPushTokenSchema } from "./push.schema";

const router = Router();
router.post("/push-tokens", requireAuth, validate({ body: registerPushTokenSchema }), registerPushToken);
router.delete("/push-tokens", requireAuth, validate({ body: unregisterPushTokenSchema }), unregisterPushToken);
export default router;
