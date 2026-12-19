import { useReducedMotion } from "motion/react";

const still = typeof location !== "undefined" && new URLSearchParams(location.search).has("still");

/** Reduced motion, or ?still (for captures): entrances are skipped and the demo rests on its finished frame. */
export function useCalm() {
  return useReducedMotion() || still;
}
