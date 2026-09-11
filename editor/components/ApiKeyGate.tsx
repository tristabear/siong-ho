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

  useEffect(() => {
    const stored = localStorage.getItem(STORAGE_KEY) ?? "";
    setKey(stored);
  }, []);

  function save() {
    const trimmed = draft.trim();
    if (!trimmed.startsWith("sk-")) return;
    localStorage.setItem(STORAGE_KEY, trimmed);
    setKey(trimmed);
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
            <li>在「Billing」加入付款方式（OpenAI 的 API 是用量計費，需要先設定才能建立金鑰）。</li>
            <li>回到「API keys」頁面，點擊「Create new secret key」。</li>
            <li>複製產生的金鑰（以 sk- 開頭），貼到上方欄位。</li>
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

  return <>{children}</>;
}

export function ApiKeyButton() {
  const [show, setShow] = useState(false);
  const [draft, setDraft] = useState("");
  const [hasKey, setHasKey] = useState(false);

  useEffect(() => {
    setHasKey(Boolean(localStorage.getItem(STORAGE_KEY)));
  }, []);

  function save() {
    const trimmed = draft.trim();
    if (!trimmed.startsWith("sk-")) return;
    localStorage.setItem(STORAGE_KEY, trimmed);
    setHasKey(true);
    setShow(false);
    setDraft("");
  }

  function clear() {
    localStorage.removeItem(STORAGE_KEY);
    setHasKey(false);
    setShow(false);
  }

  return (
    <>
      <button
        type="button"
        className={`btn btn-quiet ${hasKey ? "" : "btn-warn"}`}
        onClick={() => setShow(true)}
        title="管理 OpenAI API 金鑰"
      >
        {hasKey ? "API 金鑰 ✓" : "設定金鑰"}
      </button>

      {show && (
        <ModalPortal>
          <div className="auth-modal-backdrop" onClick={() => setShow(false)}>
            <div className="auth-modal" onClick={(e) => e.stopPropagation()}>
              <h2 className="auth-title">{hasKey ? "更換 API 金鑰" : "設定 OpenAI API 金鑰"}</h2>
              {!hasKey && (
                <p className="auth-lead">
                  前往{" "}
                  <a href="https://platform.openai.com/api-keys" target="_blank" rel="noopener noreferrer">
                    platform.openai.com/api-keys
                  </a>{" "}
                  取得金鑰。金鑰只存在這台裝置的瀏覽器中。
                </p>
              )}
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
                {hasKey && (
                  <button type="button" className="btn btn-quiet btn-danger" onClick={clear}>
                    清除
                  </button>
                )}
                <button type="button" className="btn btn-quiet" onClick={() => setShow(false)}>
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
    </>
  );
}
