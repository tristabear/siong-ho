"use client";

import { useEffect, useState } from "react";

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
  const [show, setShow] = useState(false);

  useEffect(() => {
    const stored = localStorage.getItem(STORAGE_KEY) ?? "";
    setKey(stored);
  }, []);

  function save() {
    const trimmed = draft.trim();
    if (!trimmed.startsWith("sk-")) return;
    localStorage.setItem(STORAGE_KEY, trimmed);
    setKey(trimmed);
    setShow(false);
  }

  function clear() {
    localStorage.removeItem(STORAGE_KEY);
    setKey("");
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
      {show && (
        <div className="auth-modal-backdrop" onClick={() => setShow(false)}>
          <div className="auth-modal" onClick={(e) => e.stopPropagation()}>
            <h2 className="auth-title">更換 API 金鑰</h2>
            <label className="field">
              新的金鑰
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
              <button type="button" className="btn btn-quiet btn-danger" onClick={() => { clear(); setShow(false); }}>
                清除金鑰
              </button>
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
      )}
      {children}
    </>
  );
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
      )}
    </>
  );
}
