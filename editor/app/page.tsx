import BrandHeader from "@/components/BrandHeader";

const steps = [
  "影片剪輯完成（片頭片尾、內容都剪好）之後再上傳",
  "生成逐字稿",
  "手機編輯校對、分段換行",
  "匯出標準 SRT 字幕檔，匯入回原本剪輯的 app（VLLO、Suila 等）調整樣式",
];

export default function LandingPage() {
  return (
    <>
      <div className="topbar">
        <div className="topbar-inner">
          <BrandHeader />
        </div>
      </div>

      <main className="landing">
        <section className="landing-hero">
          <h2>台灣華語上好的字幕工具</h2>
          <p className="landing-pitch">
            幫你上好字幕，精準逐字配對時間軸。
          </p>
          <a href="/app" className="btn btn-primary btn-lg">開始使用</a>
        </section>

        <section className="landing-section">
          <h3 className="landing-kicker">怎麼運作</h3>
          <p className="landing-note">
            建議把上字幕排在剪輯的最後一步——時間軸會對應到最終畫面，之後如果又剪片，
            字幕才不會跟著跑掉。
          </p>
          <ol className="landing-steps">
            {steps.map((step, i) => (
              <li className="landing-step" key={step}>
                <span className="landing-step-mark">{i + 1}</span>
                <span className="landing-step-label">{step}</span>
              </li>
            ))}
          </ol>
        </section>

        <section className="landing-cards">
          <article className="landing-card">
            <div className="landing-card-head">
              <div className="landing-card-icon">
                <span className="landing-card-icon-glyph icon-caption" aria-hidden="true" />
              </div>
              <h3 className="landing-kicker">辨識與校正</h3>
            </div>
            <p>
              OpenAI 的 GPT Transcribe 負責語音轉文字，並特別針對台灣用語校正；
              斷詞則交由中研院 CKIP 系統校正。
            </p>
          </article>

          <article className="landing-card">
            <div className="landing-card-head">
              <div className="landing-card-icon">
                <span className="landing-card-icon-glyph icon-limit" aria-hidden="true" />
              </div>
              <h3 className="landing-kicker">編輯預設</h3>
            </div>
            <p>
              工具建議每行最多 6 個字，避免字幕一次塞太多字，只會紅字提醒、不會強制，
              字數上限標準也可以自行調整。
            </p>
          </article>

          <article className="landing-card">
            <div className="landing-card-head">
              <div className="landing-card-icon">
                <span className="landing-card-icon-glyph icon-cost" aria-hidden="true" />
              </div>
              <h3 className="landing-kicker">費用</h3>
            </div>
            <p>
              託管由製作者免費提供；OpenAI 的辨識費用由使用者自行負擔（自備金鑰），
              以實際計費為準：一小時的影片，辨識費用不到一杯咖啡的錢 ฅ^•ﻌ•^ฅ
            </p>
          </article>
        </section>
      </main>
    </>
  );
}
