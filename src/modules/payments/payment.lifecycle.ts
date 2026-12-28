export type PaymentStatus =
  | "unpaid"
  | "pending"
  | "paid"
  | "failed"
  | "expired"
  | "refunded";

export type PaymentMethod = "cash_pickup" | "qris_pickup" | "gateway";

export interface PaymentSummary {
  status: PaymentStatus;
  method: PaymentMethod;
  amount: number;
  reference: string | null;
  paidAt: string | null;
}

const transitions: Record<PaymentStatus, readonly PaymentStatus[]> = {
  unpaid: ["pending", "paid"],
  pending: ["paid", "failed", "expired"],
  paid: ["refunded"],
  failed: ["pending"],
  expired: ["pending"],
  refunded: [],
};

export function canChangePaymentStatus(from: PaymentStatus, to: PaymentStatus): boolean {
  return from === to || transitions[from].includes(to);
}

export function paymentBlocksCancellation(status: PaymentStatus): boolean {
  return status === "paid" || status === "refunded" || status === "pending";
}
