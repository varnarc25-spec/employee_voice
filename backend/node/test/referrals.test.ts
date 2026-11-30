import assert from "node:assert/strict";
import test from "node:test";
import { newMemberCode, newShareId, normalizeReferralToken } from "../src/referrals.js";

test("referral tokens ignore case and punctuation", () => {
  assert.equal(normalizeReferralToken(" ev-ab12 "), "EV-AB12");
  assert.equal(normalizeReferralToken("ev/ab 12"), "EVAB12");
});

test("member codes are eight unambiguous characters", () => {
  const code = newMemberCode();
  assert.match(code, /^[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{8}$/);
  assert.match(newShareId(code), new RegExp(`^${code}-[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}$`));
});
