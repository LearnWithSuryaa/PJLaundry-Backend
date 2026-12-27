import { Router } from "express";
import { getHealthStatus, getReadiness } from "./health.controller";

const router = Router();

router.get("/health", getHealthStatus);
router.get("/ready", getReadiness);

export default router;

