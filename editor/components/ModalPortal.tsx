"use client";

import { useEffect, useState, type ReactNode } from "react";
import { createPortal } from "react-dom";

/**
 * Renders children into document.body instead of in place. `.topbar`'s
 * backdrop-filter establishes a new containing block for any position:fixed
 * descendant (same CSS rule as transform/filter/perspective) — without this,
 * a modal triggered from inside the topbar positions itself relative to the
 * topbar's own small box instead of the actual viewport, landing off-screen.
 */
export default function ModalPortal({ children }: { children: ReactNode }) {
  const [mounted, setMounted] = useState(false);
  useEffect(() => setMounted(true), []);
  if (!mounted) return null;
  return createPortal(children, document.body);
}
