import { Router } from "express";
import { requireAuth, requireRole } from "../../middleware/auth.middleware";
import { validate } from "../../middleware/validate.middleware";
import { sendSuccess } from "../../utils/response";
import * as admin from "./admin.controller";
import { paymentConfirmationBody, adminIdParams, adminListQuery, orderStatusBody, outletBody, promoBody, reviewVisibilityBody, serviceBody, serviceUpdateBody } from "./admin.schema";

const router = Router();

// Lets the web client verify that its current session has the admin role.
router.get("/admin/session", requireAuth, requireRole("admin"), (req, res) => {
  sendSuccess(res, "Sesi admin valid.", {
    user_id: req.user!.id,
    role: req.user!.appRole,
  });
});

router.use("/admin", requireAuth, requireRole("admin"));
router.get("/admin/services", validate({ query: adminListQuery }), admin.listServices);
router.post("/admin/services", validate({ body: serviceBody }), admin.createService);
router.put("/admin/services/:id", validate({ params: adminIdParams, body: serviceUpdateBody }), admin.updateService);
router.get("/admin/promos", validate({ query: adminListQuery }), admin.listPromos);
router.post("/admin/promos", validate({ body: promoBody }), admin.createPromo);
router.put("/admin/promos/:id", validate({ params: adminIdParams, body: promoBody }), admin.updatePromo);
router.get("/admin/outlets", validate({ query: adminListQuery }), admin.listOutlets);
router.post("/admin/outlets", validate({ body: outletBody }), admin.createOutlet);
router.put("/admin/outlets/:id", validate({ params: adminIdParams, body: outletBody }), admin.updateOutlet);
router.get("/admin/orders", validate({ query: adminListQuery }), admin.listOrders);
router.get("/admin/orders/:id/payments", validate({ params: adminIdParams }), admin.listOrderPaymentRecords);
router.get("/admin/orders/:id/status-history", validate({ params: adminIdParams }), admin.listOrderStatusHistory);
router.patch("/admin/orders/:id/status", validate({ params: adminIdParams, body: orderStatusBody }), admin.changeOrderStatus);
router.patch("/admin/orders/:id/payment", validate({ params: adminIdParams, body: paymentConfirmationBody }), admin.confirmOrderPayment);
router.get("/admin/reviews", validate({ query: adminListQuery }), admin.listReviews);
router.patch("/admin/reviews/:id/visibility", validate({ params: adminIdParams, body: reviewVisibilityBody }), admin.setReviewVisibility);

export default router;
