import { Router } from "express";
import { requireAuth } from "../../middleware/auth.middleware";
import { z } from "zod";
import { validate } from "../../middleware/validate.middleware";
import {
  handleCreateOrder,
  handleCancelOrder,
  handleResolveCheckout,
  handleQuoteOrder,
  handleGetMyOrders,
  handleGetOrderDetail,
} from "./order.controller";
import {
  createOrderBodySchema,
  quoteOrderBodySchema,
  getMyOrdersQuerySchema,
  getOrderDetailParamsSchema,
} from "./order.schema";

const router = Router();

router.post("/orders/quote", requireAuth, validate({ body: quoteOrderBodySchema }), handleQuoteOrder);

router.post(
  "/orders",
  requireAuth,
  validate({ body: createOrderBodySchema }),
  handleCreateOrder
);

router.get(
  "/orders/me",
  requireAuth,
  validate({ query: getMyOrdersQuerySchema }),
  handleGetMyOrders
);

router.post("/orders/requests/:key/resolve", requireAuth, validate({ params: z.object({ key: z.string().min(8).max(100) }) }), handleResolveCheckout);

router.post("/orders/:id/cancel", requireAuth, validate({ params: getOrderDetailParamsSchema }), handleCancelOrder);

router.get(
  "/orders/:id",
  requireAuth,
  validate({ params: getOrderDetailParamsSchema }),
  handleGetOrderDetail
);

export default router;

