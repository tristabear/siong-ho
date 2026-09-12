// editor/components/LoginPromptStep.tsx
"use client";

import BrandHeader from "@/components/BrandHeader";
import PasswordAuthForm from "@/components/PasswordAuthForm";
import type { SupabaseAuth } from "@/lib/supabase/useSupabaseAuth";

type Props = {
  onSkip(): void;
} & Pick<SupabaseAuth, "signInWithPassword" | "signUpWithPassword">;

export default function LoginPromptStep({ onSkip, signInWithPassword, signUpWithPassword }: Props) {
  return (
    <>
      <div className="topbar">
        <div className="topbar-inner">
          <BrandHeader />
        </div>
      </div>

      <main className="shell">
        <section className="onboarding-step">
          <h2 className="onboarding-heading">要辦一個帳號嗎？</h2>

          <div className="onboarding-columns">
            <div className="onboarding-card">
              <p className="onboarding-kicker">第一次使用</p>
              <h3>建立帳號</h3>
              <ul className="onboarding-benefits">
                <li>跨裝置查看已儲存的專案</li>
                <li>建立專屬於你的詞彙修正清單</li>
              </ul>
              <PasswordAuthForm
                signInWithPassword={signInWithPassword}
                signUpWithPassword={signUpWithPassword}
                defaultMode="signup"
              />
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
        </section>
      </main>
    </>
  );
}
