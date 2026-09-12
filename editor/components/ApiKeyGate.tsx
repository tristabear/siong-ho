"use client";

import { useEffect, useState } from "react";
import ModalPortal from "@/components/ModalPortal";

const STORAGE_KEY = "caption-tool/openai-key@1";

export function getStoredApiKey(): string {
  if (typeof window === "undefined") return "";
  return localStorage.getItem(STORAGE_KEY) ?? "";
}

type Props = {
  children: React.ReactNode;
};

export default function ApiKeyGate({ children }: Props) {
  const [key, setKey] = useState<string | null>(null);
  const [draft, setDraft] = useState("");
  const [showChange, setShowChange] = useState(false);

  useEffect(() => {
    const stored = localStorage.getItem(STORAGE_KEY) ?? "";
    setKey(stored);
  }, []);

  function save() {
    const trimmed = draft.trim();
    if (!trimmed.startsWith("sk-")) return;
    localStorage.setItem(STORAGE_KEY, trimmed);
    setKey(trimmed);
    setShowChange(false);
    setDraft("");
  }

  function clear() {
    localStorage.removeItem(STORAGE_KEY);
    setKey("");
    setShowChange(false);
  }

  // Still mounting — don't flash the gate on a returning user.
  if (key === null) return null;

  if (!key) {
    return (
      <section className="panel">
        <h2 className="panel-title">設定 OpenAI API 金鑰</h2>
        <p className="panel-lead">
          本工具使用的是和 ChatGPT 同一間公司（OpenAI）提供的「語音轉文字」服務。
          為了使用這項服務，您需要提供一組專屬的「通行碼（即 API 金鑰）」。
          使用您自己的通行碼，費用會直接由您的 OpenAI 帳號扣款，大約一分鐘
          只需 0.19 台幣 ᯠ_   ̫ _ᯄ
          <br />
          🔒 安全提示：您的通行碼只會安全地存放在「這台手機」上，絕對不會傳送給我們。
          也因為這樣，通行碼是跟著「裝置」而不是跟著「帳號」～
          如果換了別台裝置，或是這台裝置切換給其他人登入，都需要重新輸入一次喔！
        </p>
        <p className="panel-lead">
          沒有金鑰？前往{" "}
          <a href="https://platform.openai.com/api-keys" target="_blank" rel="noopener noreferrer">
            platform.openai.com/api-keys
          </a>{" "}
          建立一組。
        </p>
        <label className="field">
          API 金鑰
          <input
            type="password"
            value={draft}
            onChange={(e) => setDraft(e.target.value)}
            onKeyDown={(e) => e.key === "Enter" && save()}
            placeholder="sk-proj-…"
            autoFocus
          />
        </label>

        <details className="key-help">
          <summary>怎麼取得金鑰？</summary>
          <ol>
            <li>前往 platform.openai.com/api-keys，用 Google、Microsoft 等帳號或電子郵件註冊。</li>
            <li>新帳號會請你命名一個組織（Organization）與專案（Project），並選擇方案 —— 選「Free」即可。</li>
            <li>
              系統會自動建立一組金鑰並顯示出來，請即！刻！複製它（以 sk- 開頭），並貼到上方欄位。
              <br />
              注意：此金鑰只會顯示一次，離開頁面後就無法重新查看囉！
            </li>
          </ol>
          <p>
            已經有 OpenAI 帳號的話，直接在「API keys」頁面點「Create new secret key」；
            專案（Project）名稱可以自行訂定或延續預設、有效期限（Expiration）選「No
            expiration」（永不過期）。
          </p>
          <p>
            之後如果免費額度用完，可以在 OpenAI 首頁的「Add credits（加值）」，或選單（≡）裡的
            「Billing（帳務）」加額度。
          </p>
        </details>

        <div className="auth-actions">
          <button
            type="button"
            className="btn btn-primary"
            onClick={save}
            disabled={!draft.trim().startsWith("sk-")}
          >
            儲存並繼續
          </button>
        </div>
      </section>
    );
  }

  return (
    <>
      <div className="key-manage-row">
        <button type="button" className="btn btn-quiet btn-sm" onClick={() => setShowChange(true)}>
          更換 API 金鑰
        </button>
      </div>

      {showChange && (
        <ModalPortal>
          <div className="auth-modal-backdrop" onClick={() => setShowChange(false)}>
            <div className="auth-modal" onClick={(e) => e.stopPropagation()}>
              <h2 className="auth-title">更換 API 金鑰</h2>
              <label className="field">
                API 金鑰
                <input
                  type="password"
                  value={draft}
                  onChange={(e) => setDraft(e.target.value)}
                  onKeyDown={(e) => e.key === "Enter" && save()}
                  placeholder="sk-proj-…"
                  autoFocus
                />
              </label>
              <div className="auth-actions">
                <button type="button" className="btn btn-quiet btn-danger" onClick={clear}>
                  清除
                </button>
                <button type="button" className="btn btn-quiet" onClick={() => setShowChange(false)}>
                  取消
                </button>
                <button
                  type="button"
                  className="btn btn-primary"
                  onClick={save}
                  disabled={!draft.trim().startsWith("sk-")}
                >
                  儲存
                </button>
              </div>
            </div>
          </div>
        </ModalPortal>
      )}

      {children}
    </>
  );
}
