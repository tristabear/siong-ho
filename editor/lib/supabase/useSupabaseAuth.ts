"use client";

import { useEffect, useMemo, useState } from "react";
import type { User } from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/client";

export type SupabaseAuth = {
  /** undefined while the initial session check is in flight, null once confirmed logged out. */
  user: User | null | undefined;
  signInWithGoogle(next?: string): Promise<void>;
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

  async function signInWithGoogle(next: string = "/") {
    await supabase.auth.signInWithOAuth({
      provider: "google",
      options: { redirectTo: `${location.origin}/auth/callback?next=${encodeURIComponent(next)}` },
    });
  }

  async function signOut() {
    await supabase.auth.signOut();
  }

  return { user, signInWithGoogle, signOut };
}
