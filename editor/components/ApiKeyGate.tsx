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
          本工具使用 OpenAI 的語音辨識 API。請輸入您自己的金鑰，費用直接由您的帳號產生，
          金鑰只儲存在這台裝置的瀏覽器中，不會上傳到伺服器。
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
            <li>前往 platform.openai.com，註冊或登入帳號。</li>
            <li>
              左側選單找到「Billing」，加入一組付款方式（OpenAI 是用量計費，需要先設定
              付款方式才能建立金鑰；用量非常低，一小時影片的辨識費用通常不到一杯咖啡）。
            </li>
            <li>前往「API keys」頁面，點擊「Create new secret key」。</li>
            <li>如果它要你選擇「Project」：保留預設的項目即可，不需要另外建立。</li>
            <li>
              如果它問「Expiration」（金鑰有效期限）：選「No expiration」（永不過期），
              否則金鑰到期後會失效，屆時得回來重新設定一次。
            </li>
            <li>點擊「Create secret key」，複製出現的金鑰（以 sk- 開頭），貼到上方欄位。</li>
          </ol>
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
