"use client";

import { useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Entry = { id: string; source: string; target: string };

export default function GlossaryPage() {
  const [loggedIn, setLoggedIn] = useState<boolean | null>(null);
  const [entries, setEntries] = useState<Entry[]>([]);
  const [source, setSource] = useState("");
  const [target, setTarget] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    const supabase = createClient();
    supabase.auth.getUser().then(({ data }) => {
      setLoggedIn(Boolean(data.user));
      if (data.user) load();
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  async function load() {
    try {
      const res = await fetch("/api/glossary");
      if (!res.ok) {
        const body = await res.json().catch(() => ({}));
        setError(body.error ?? "載入詞彙失敗，請稍後再試。");
        return;
      }
      setEntries(await res.json());
    } catch {
      setError("載入詞彙失敗，請稍後再試。");
    }
  }

  async function addEntry(e: FormEvent) {
    e.preventDefault();
    if (!target.trim()) return;
    setSaving(true);
    setError(null);
    const res = await fetch("/api/glossary", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ source: source.trim(), target: target.trim() }),
    });
    setSaving(false);
    if (!res.ok) {
      const body = await res.json().catch(() => ({}));
      setError(body.error ?? "新增失敗，請稍後再試。");
      return;
    }
    setSource("");
    setTarget("");
    load();
  }

  async function removeEntry(id: string) {
    setError(null);
    try {
      const res = await fetch(`/api/glossary/${id}`, { method: "DELETE" });
      if (!res.ok) {
        const body = await res.json().catch(() => ({}));
        setError(body.error ?? "刪除失敗，請稍後再試。");
        return;
      }
      load();
    } catch {
      setError("刪除失敗，請稍後再試。");
    }
  }

  if (loggedIn === null) return null;

  if (!loggedIn) {
    return (
      <main className="shell">
        <section className="panel">
          <h2 className="panel-title">我的詞彙</h2>
          <p className="panel-lead">登入後即可建立專屬於你的詞彙修正清單。</p>
          <a href="/app" className="btn btn-primary">回到編輯器登入</a>
        </section>
      </main>
    );
  }

  return (
    <main className="shell">
      <section className="panel">
        <div className="panel-header">
          <h2 className="panel-title">我的詞彙</h2>
          <a href="/app" className="btn btn-quiet">返回編輯器</a>
        </div>
        <p className="panel-lead">
          新增的詞彙會在你自己的逐字稿中自動修正，優先於系統內建的共用詞彙。
        </p>

        <form onSubmit={addEntry} className="glossary-form">
          <label className="field">
            正確字詞
            <input value={target} onChange={(e) => setTarget(e.target.value)} placeholder="例：都發局" />
          </label>
          <label className="field">
            常見錯誤打法（選填）
            <input
              value={source}
              onChange={(e) => setSource(e.target.value)}
              placeholder="如果知道常打錯成什麼，可以填在這裡"
            />
          </label>
          <button type="submit" className="btn btn-primary" disabled={saving || !target.trim()}>
            新增
          </button>
        </form>
        {error && <p className="error">{error}</p>}

        <ul className="glossary-list">
          {entries.map((entry) => (
            <li key={entry.id} className="glossary-item">
              <span>
                {entry.source === entry.target ? (
                  <>
                    {entry.target} <span className="glossary-hint-tag">（僅提示，無自動替換）</span>
                  </>
                ) : (
                  `${entry.source} → ${entry.target}`
                )}
              </span>
              <button
                type="button"
                className="btn btn-quiet btn-sm btn-danger"
                onClick={() => removeEntry(entry.id)}
              >
                刪除
              </button>
            </li>
          ))}
          {entries.length === 0 && <li className="glossary-empty">還沒有新增任何詞彙。</li>}
        </ul>
      </section>
    </main>
  );
}
