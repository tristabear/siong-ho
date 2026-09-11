"use client";

import { useState } from "react";
import type { SupabaseAuth } from "@/lib/supabase/useSupabaseAuth";
import ModalPortal from "@/components/ModalPortal";

type Props = Pick<SupabaseAuth, "user" | "signInWithGoogle" | "sendMagicLink" | "signOut">;

export default function AuthPanel({ user, signInWithGoogle, sendMagicLink, signOut }: Props) {
  const [showLogin, setShowLogin] = useState(false);
  const [email, setEmail] = useState("");
  const [sent, setSent] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function handleSendMagicLink() {
    if (!email.trim()) return;
    setLoading(true);
    setError(null);
    const errorMessage = await sendMagicLink(email.trim(), "/app");
    setLoading(false);
    if (errorMessage) {
      setError(errorMessage);
    } else {
      setSent(true);
    }
  }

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

          {!sent ? (
            <>
              <button type="button" className="btn btn-google" onClick={() => signInWithGoogle("/app")}>
                使用 Google 帳號登入
              </button>

              <div className="auth-divider"><span>或</span></div>

              <label className="field">
                電子郵件（發送一次性連結）
                <input
                  type="email"
                  value={email}
                  onChange={(e) => setEmail(e.target.value)}
                  onKeyDown={(e) => e.key === "Enter" && handleSendMagicLink()}
                  placeholder="you@example.com"
                  autoFocus
                />
              </label>
              {error && <p className="auth-error">{error}</p>}
              <div className="auth-actions">
                <button type="button" className="btn btn-quiet" onClick={() => setShowLogin(false)}>
                  取消
                </button>
                <button
                  type="button"
                  className="btn btn-primary"
                  onClick={handleSendMagicLink}
                  disabled={loading || !email.trim()}
                >
                  {loading ? "傳送中…" : "傳送連結"}
                </button>
              </div>
            </>
          ) : (
            <div className="auth-sent">
              <p>已寄出！請查看 <strong>{email}</strong> 的收件匣，點擊連結即可登入。</p>
              <button type="button" className="btn" onClick={() => { setSent(false); setShowLogin(false); }}>
                關閉
              </button>
            </div>
          )}
        </div>
      </div>
    </ModalPortal>
  );
}
