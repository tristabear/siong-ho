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
          金鑰只儲存在這台裝置的瀏覽器中，不會上傳到伺服器。也因為這樣，金鑰是跟著「這台
          裝置」，不是跟著「帳號」——換一台裝置，或同一台裝置給別人登入，都要重新輸入一次。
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
            <li>前往 platform.openai.com/api-keys，用 Google、Microsoft 帳號或電子郵件註冊。</li>
            <li>新帳號會請你命名一個組織（同時作為預設專案名稱），並選擇方案——選「Free」即可。</li>
            <li>系統會自動建立一組金鑰並顯示出來，複製它（以 sk- 開頭）貼到上方欄位。</li>
          </ol>
          <p>
            已經有 OpenAI 帳號的話，直接在「API keys」頁面點「Create new secret key」；
            如果跳出視窗問 Project 或 Expiration，Project 選預設、Expiration 選「No
            expiration」（永不過期）。
          </p>
          <p>
            之後如果免費額度用完，可以在首頁的「Add credits」，或選單（≡）裡的
            「Go to billing」加值——用量非常低，一小時影片的辨識費用通常不到一杯咖啡。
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
