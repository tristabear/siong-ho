"use client";

import { useState } from "react";
import type { SupabaseAuth } from "@/lib/supabase/useSupabaseAuth";
import ModalPortal from "@/components/ModalPortal";
import PasswordAuthForm from "@/components/PasswordAuthForm";

type Props = Pick<SupabaseAuth, "user" | "signInWithPassword" | "signUpWithPassword" | "signOut">;

export default function AuthPanel({ user, signInWithPassword, signUpWithPassword, signOut }: Props) {
  const [showLogin, setShowLogin] = useState(false);

  if (user) {
    return (
      <div className="auth-user">
        <span className="auth-email">{user.email}</span>
        <button type="button" className="btn btn-quiet" onClick={signOut}>
          登出
        </button>
      </div>
    );
  }

  if (!showLogin) {
    return (
      <button type="button" className="btn btn-quiet" onClick={() => setShowLogin(true)}>
        登入
      </button>
    );
  }

  return (
    <ModalPortal>
      <div className="auth-modal-backdrop" onClick={() => setShowLogin(false)}>
        <div className="auth-modal" onClick={(e) => e.stopPropagation()}>
          <h2 className="auth-title">登入</h2>
          <p className="auth-lead">登入後可跨裝置儲存專案與詞彙表。</p>

          <PasswordAuthForm signInWithPassword={signInWithPassword} signUpWithPassword={signUpWithPassword} />

          <div className="auth-actions">
            <button type="button" className="btn btn-quiet" onClick={() => setShowLogin(false)}>
              取消
            </button>
          </div>
        </div>
      </div>
    </ModalPortal>
  );
}
