import { z } from "zod";

const pageQuery = z.object({
  page: z.string().optional().default("1").transform(Number).refine((n) => Number.isInteger(n) && n > 0),
  limit: z.string().optional().default("20").transform(Number).refine((n) => Number.isInteger(n) && n > 0 && n <= 100),
  status: z.enum(["pending", "confirmed", "pickup_scheduled", "processing", "completed", "cancelled"]).optional(),
});

export const adminListQuery = pageQuery;
export const adminIdParams = z.object({ id: z.string().min(1).max(50) });
const serviceFields = z.object({
  id: z.string().min(1).max(50), name: z.string().min(1).max(100),
  category: z.enum(["kiloan", "satuan", "special"]), price: z.number().nonnegative(),
  unit: z.string().min(1).max(20), min_order: z.number().int().positive(),
  max_order: z.number().int().positive(), duration: z.string().min(1).max(50),
  icon: z.string().min(1).max(50), is_express: z.boolean(), tagline: z.string().min(1),
  features: z.array(z.string()), is_active: z.boolean(),
});
export const serviceBody = serviceFields.refine((v) => v.max_order >= v.min_order, { message: "max_order harus >= min_order" });
export const serviceUpdateBody = serviceFields.omit({ id: true }).refine(
  (v) => v.max_order >= v.min_order,
  { message: "max_order harus >= min_order" },
);
export const promoBody = z.object({
  code: z.string().trim().min(1).max(30).transform((code) => code.toUpperCase()), title: z.string().min(1).max(100), description: z.string().min(1),
  discount_type: z.enum(["percentage", "fixed"]), discount_value: z.number().positive(),
  min_order_amount: z.number().nonnegative(), max_discount: z.number().positive().nullable(),
  start_date: z.string().datetime(), end_date: z.string().datetime(), is_active: z.boolean(),
  max_uses: z.number().int().positive().nullable().optional(),
  max_uses_per_user: z.number().int().positive().nullable().optional(),
  first_order_only: z.boolean().optional(),
  express_only: z.boolean().optional(),
  eligible_categories: z.array(z.enum(["kiloan", "satuan", "special"])).min(1).nullable().optional(),
}).refine((v) => new Date(v.end_date) > new Date(v.start_date), { message: "end_date harus setelah start_date" })
  .refine((v) => v.discount_type !== "percentage" || v.discount_value <= 100, { message: "Diskon persentase maksimal 100" });
export const outletBody = z.object({
  name: z.string().min(1).max(100), address: z.string().min(1), phone: z.string().min(1).max(20),
  opening_hours: z.string().min(1).max(50), latitude: z.number().min(-90).max(90).nullable(),
  longitude: z.number().min(-180).max(180).nullable(), is_active: z.boolean(),
  pickup_slot_capacity: z.number().int().positive().optional(),
});
export const reviewVisibilityBody = z.object({ is_published: z.boolean() });
export const orderStatusBody = z.object({
  status: z.enum(["confirmed", "pickup_scheduled", "processing", "completed", "cancelled"]),
  reason: z.string().max(500).optional(),
}).refine((v) => v.status !== "cancelled" || !!v.reason?.trim(), { message: "Alasan pembatalan wajib diisi" });


export const paymentConfirmationBody = z.object({ payment_method: z.enum(["qris_pickup", "cash_pickup"]) });
