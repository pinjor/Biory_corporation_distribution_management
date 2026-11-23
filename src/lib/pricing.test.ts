import { describe, expect, it } from "vitest";
import { checkDiscounts, computeOrderTotals, outstandingDue, paymentStatus, standardDiscountPctOfTp, tradePrice } from "./pricing";

const policy = { so_discount_max_pct: 5, extra_discount_max_pct: 20, extra_discount_so_limit_pct: 5 };

describe("pricing rules", () => {
  it("MRP 450 at factor 1.175 gives TP 382.98 and a 67.02 standard discount", () => {
    const tp = tradePrice(450, 1.175);
    expect(tp).toBe(382.98);
    expect(standardDiscountPctOfTp(1.175)).toBe(17.5);
    expect(Math.round((450 - tp) * 100) / 100).toBe(67.02);
  });

  it("SO and special discounts are both taken off TP", () => {
    const t = computeOrderTotals([{ mrp: 450, base_trp: 382.98, qty: 1 }], 2.5, 10);
    expect(t.soAmt).toBe(9.57);
    expect(t.net).toBe(335.11);
    expect(t.extraAmt).toBe(38.3);
    expect(t.standardDiscount).toBe(67.02);
  });

  it("SO discount above 5% is rejected", () => {
    expect(checkDiscounts(5.5, 0, policy).errors.length).toBe(1);
    expect(checkDiscounts(5, 0, policy).errors.length).toBe(0);
  });

  it("special discount above its cap is rejected", () => {
    expect(checkDiscounts(0, 60.5, { ...policy, extra_discount_max_pct: 60 }).errors.length).toBe(1);
    expect(checkDiscounts(0, 60, { ...policy, extra_discount_max_pct: 60 }).errors.length).toBe(0);
  });

  it("extra discount above the 5% SO authority needs approval", () => {
    expect(checkDiscounts(0, 5, policy).needsApproval).toBe(false);
    expect(checkDiscounts(0, 7, policy).needsApproval).toBe(true);
  });

  it("due is delivered value minus valid collections (৳10,000 − ৳6,000 = ৳4,000)", () => {
    expect(outstandingDue(10000, [6000])).toBe(4000);
  });

  it("payment status follows collections against delivered value", () => {
    expect(paymentStatus(8500, 0, false)).toBe("UNPAID");
    expect(paymentStatus(8500, 6500, true)).toBe("PARTIALLY_PAID");
    expect(paymentStatus(8500, 8500, true)).toBe("PAID");
    expect(paymentStatus(5000, 5000, false)).toBe("PARTIALLY_PAID");
  });
});
