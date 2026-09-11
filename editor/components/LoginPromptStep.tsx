// editor/components/LoginPromptStep.tsx
"use client";

import { useState } from "react";
import BrandHeader from "@/components/BrandHeader";
import type { SupabaseAuth } from "@/lib/supabase/useSupabaseAuth";

type Props = {
  onSkip(): void;
  signInWithGoogle: SupabaseAuth["signInWithGoogle"];
  sendMagicLink: SupabaseAuth["sendMagicLink"];
};

export default function LoginPromptStep({ onSkip, signInWithGoogle, sendMagicLink }: Props) {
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

  return (
    <>
      <div className="topbar">
        <div className="topbar-inner">
          <BrandHeader />
        </div>
      </div>

      <main className="shell">
        <section className="onboarding-step">
          <h2 className="onboarding-heading">要登入嗎？</h2>

          {sent ? (
            <div className="panel auth-sent">
              <p>已寄出！請查看 <strong>{email}</strong> 的收件匣，點擊連結即可登入。</p>
            </div>
          ) : (
            <div className="onboarding-columns">
              <div className="onboarding-card">
                <p className="onboarding-kicker">有帳號</p>
                <h3>登入</h3>
                <ul className="onboarding-benefits">
                  <li>跨裝置查看已儲存的專案</li>
                  <li>建立專屬於你的詞彙修正清單</li>
                </ul>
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
                  />
                </label>
                {error && <p className="auth-error">{error}</p>}
                <button
                  type="button"
                  className="btn btn-primary"
                  onClick={handleSendMagicLink}
                  disabled={loading || !email.trim()}
                >
                  {loading ? "傳送中…" : "傳送連結"}
                </button>
              </div>

              <div className="onboarding-or"><span>或</span></div>

              <div className="onboarding-card">
                <p className="onboarding-kicker">先試用看看</p>
                <h3>不登入，直接使用</h3>
                <p className="panel-lead">
                  不登入也能用，我們不會儲存任何帳號資料或完成的字幕專案，完成後直接匯出即可。
                </p>
                <button type="button" className="btn btn-primary" onClick={onSkip}>
                  略過，直接開始
                </button>
              </div>
            </div>
          )}
        </section>
      </main>
    </>
  );
}
