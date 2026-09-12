"use client";

import { useEffect, useMemo, useState } from "react";
import type { User } from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/client";

export type SupabaseAuth = {
  /** undefined while the initial session check is in flight, null once confirmed logged out. */
  user: User | null | undefined;
  /** Returns an error message on failure, null on success. */
  signInWithPassword(email: string, password: string): Promise<string | null>;
  /** Returns an error message on failure, null on success. Signs the user in
   * immediately — email confirmation is disabled in Supabase for this
   * project, so there is no round trip through an inbox. */
  signUpWithPassword(email: string, password: string): Promise<string | null>;
  signOut(): Promise<void>;
};

// Supabase's GoTrue returns these as plain English strings — there's no
// error code to switch on for the common cases, only substring matching.
// Anything unrecognized falls back to a generic Chinese message rather
// than leaking English to the user.
function translateAuthError(message: string): string {
  const lower = message.toLowerCase();
  if (lower.includes("invalid login credentials")) return "電子郵件或密碼不正確。";
  if (lower.includes("already registered") || lower.includes("already exists")) {
    return "這個電子郵件已經註冊過了，請改用登入。";
  }
  if (lower.includes("password should be at least")) return "密碼至少需要 6 個字元。";
  if (lower.includes("unable to validate email") || lower.includes("invalid email")) {
    return "電子郵件格式不正確。";
  }
  if (lower.includes("email not confirmed")) return "這個帳號尚未完成驗證。";
  if (lower.includes("rate limit")) return "嘗試次數過多，請稍後再試。";
  return "發生錯誤，請稍後再試。";
}

export function useSupabaseAuth(): SupabaseAuth {
  const [user, setUser] = useState<User | null | undefined>(undefined);
  const supabase = useMemo(() => createClient(), []);

  useEffect(() => {
    supabase.auth.getUser().then(({ data }) => setUser(data.user));

    const { data: listener } = supabase.auth.onAuthStateChange((_event, session) => {
      setUser(session?.user ?? null);
    });

    return () => listener.subscription.unsubscribe();
  }, [supabase]);

  async function signInWithPassword(email: string, password: string): Promise<string | null> {
    const { error } = await supabase.auth.signInWithPassword({ email, password });
    return error ? translateAuthError(error.message) : null;
  }

  async function signUpWithPassword(email: string, password: string): Promise<string | null> {
    const { error } = await supabase.auth.signUp({ email, password });
    return error ? translateAuthError(error.message) : null;
  }

  async function signOut() {
    await supabase.auth.signOut();
  }

  return { user, signInWithPassword, signUpWithPassword, signOut };
}
