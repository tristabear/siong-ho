"use client";

import { useState } from "react";
import type { SupabaseAuth } from "@/lib/supabase/useSupabaseAuth";

type Props = Pick<SupabaseAuth, "signInWithPassword" | "signUpWithPassword"> & {
  /** Most first-time visitors don't have an account yet, so callers on a
   * first-run screen should default to "signup"; a "登入" button elsewhere
   * in the app should default to "signin". */
  defaultMode?: "signin" | "signup";
};

export default function PasswordAuthForm({
  signInWithPassword,
  signUpWithPassword,
  defaultMode = "signin",
}: Props) {
  const [mode, setMode] = useState<"signin" | "signup">(defaultMode);
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function handleSubmit() {
    if (!email.trim() || !password) return;
    setLoading(true);
    setError(null);
    const errorMessage =
      mode === "signin"
        ? await signInWithPassword(email.trim(), password)
        : await signUpWithPassword(email.trim(), password);
    setLoading(false);
    // On success the auth-state listener updates `user` and the parent
    // re-renders past this form — nothing else to do here.
    if (errorMessage) setError(errorMessage);
  }

  return (
    <>
      <label className="field">
        電子郵件
        <input
          type="email"
          value={email}
          onChange={(e) => setEmail(e.target.value)}
          placeholder="you@example.com"
          autoComplete="email"
        />
      </label>
      <label className="field">
        密碼
        <input
          type="password"
          value={password}
          onChange={(e) => setPassword(e.target.value)}
          onKeyDown={(e) => e.key === "Enter" && handleSubmit()}
          placeholder={mode === "signup" ? "至少 6 個字元" : "••••••••"}
          autoComplete={mode === "signin" ? "current-password" : "new-password"}
        />
      </label>
      {error && <p className="auth-error">{error}</p>}
      <button
        type="button"
        className="btn btn-primary"
        onClick={handleSubmit}
        disabled={loading || !email.trim() || !password}
      >
        {loading ? "處理中…" : mode === "signin" ? "登入" : "建立帳號"}
      </button>
      <button
        type="button"
        className="btn btn-quiet btn-sm"
        onClick={() => {
          setMode(mode === "signin" ? "signup" : "signin");
          setError(null);
        }}
      >
        {mode === "signin" ? "還沒有帳號？建立一個" : "已經有帳號了？登入"}
      </button>
    </>
  );
}
