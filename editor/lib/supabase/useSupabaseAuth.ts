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
    return error ? error.message : null;
  }

  async function signUpWithPassword(email: string, password: string): Promise<string | null> {
    const { error } = await supabase.auth.signUp({ email, password });
    return error ? error.message : null;
  }

  async function signOut() {
    await supabase.auth.signOut();
  }

  return { user, signInWithPassword, signUpWithPassword, signOut };
}
