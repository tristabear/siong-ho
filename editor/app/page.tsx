export default function LandingPage() {
  return (
    <main className="landing">
      <section className="landing-hero">
        <h1>上好</h1>
        <p className="landing-pitch">
          台灣華語 siōng hó 的字幕工具，幫你上好字幕，精準逐字配對時間軸。
        </p>
        <a href="/app" className="btn btn-primary">開始使用</a>
      </section>

      <section className="landing-section">
        <h2>怎麼運作</h2>
        <p>
          上傳影片 → 生成逐字稿 → 手機編輯校對、分段換行 → 匯出標準 SRT
          字幕檔，可直接匯入 VLLO、Suila 等手機影片剪輯 app。
        </p>
      </section>

      <section className="landing-section">
        <h2>辨識與校正</h2>
        <p>
          OpenAI 的 GPT Transcribe 負責語音轉文字，並特別針對台灣用語校正；
          斷詞則交由中研院（Academia Sinica）CKIP 系統校正。
        </p>
      </section>

      <section className="landing-section">
        <h2>編輯預設</h2>
        <p>
          每行預設最多 6 個字，避免字幕一次塞太多字，這個數字可以隨時調整。
        </p>
      </section>

      <section className="landing-section">
        <h2>費用</h2>
        <p>
          託管由製作者免費提供；OpenAI 的辨識費用由使用者自行負擔（自備金鑰），
          以實際計費為準 —— 一小時的影片，辨識費用還不到一杯咖啡的錢。
        </p>
      </section>

      <div className="landing-cta">
        <a href="/app" className="btn btn-primary">開始使用</a>
      </div>
    </main>
  );
}
