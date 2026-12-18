# App Store submission — 上好 siōng-hó 1.0

Draft listing, App Store Connect answers and the steps to submit. Modelled on 有影's `docs/app-store/listing.md`.
Primary language: 繁體中文（台灣）. The app has no English interface, so an English listing is optional; skip it for 1.0.
Apple's limits: name and subtitle 30 characters, promotional text 170, description 4,000, keywords 100 bytes (a Chinese character is 3 bytes).

---

## Before you submit

1. **Try the TestFlight build** on your iPhone: onboarding, model download, one video end to end, export to 有影.
2. **Screenshots, preview and store art: done.**
   - Screenshots: `docs/app-store/screenshots/zh-Hant/`, six at 1320 × 2868 for the 6.9" box (welcome, editor, processing, home, glossary, guide). `medium-6.3/` holds the same six at 1206 × 2622 for the 6.3" box. Taken in the iPhone 17 Pro Max simulator with the demo projects (Meijia voice, real on-device timing and line breaks), flattened with `ios/scripts/flatten_png.swift`.
   - App preview: `docs/app-store/preview/app-preview-6.9.mp4`, 28.5 s, 886 × 1920, 30 fps, silent stereo track. Processing is sped up; the rest is real time. Upload it in the 6.9" box above the screenshots.
   - Header and Search Results images (optional, iOS 27 and later): `docs/app-store/creative/zh-Hant/header.png` (3840 × 1646) and `search-results.png` (3840 × 2560), made by `ios/scripts/build_store_art.py`. In App Store Connect: Product Page Information → Header and Search Results.
3. **Support and privacy pages.** Two pages, e.g. a Google Site like 有影's: `…/siong-ho/home` and `…/siong-ho/privacy`. Privacy text is drafted below.
4. **A key for App Review.** Reviewers can't use the app without an OpenAI key, and Apple rejects apps it can't fully test (guideline 2.1). On platform.openai.com make a separate project, e.g. "App Review", with a monthly budget of about US$5, create a key in it, and paste it into the review notes yourself. Delete it after approval.
5. **A sample video for App Review.** A short clip with Mandarin speech, linked in the notes so the reviewer can save it to Photos or Files. The text-to-speech clip used in testing (`tools/parity`) works and has no rights issues.
6. **Licence names in the app (recommended).** The credits in 關於 link the models but don't name their licences. Add "（GPL-3.0）" after CKIP and "（Apache-2.0）" after wav2vec2, linking the Hugging Face page that holds the licence texts.

---

## 繁體中文（台灣）

**名稱 Name** (18/30)
上好 siōng-hó：台灣華語字幕

**副標題 Subtitle** (10/30)
精準上好台灣華語字幕

**宣傳文字 Promotional text** (can change any time without a new version)
影片剪好，字幕交給上好。逐字對齊時間軸、斷行不拆詞，校對完匯出 SRT，直接匯入剪輯 App。

**描述 Description**
上好是為台灣華語影片做的字幕工具。先在剪輯 App 完成影片，再用上好產生字幕：逐字稿、時間軸、斷行一次完成，校對後匯出 SRT 檔，匯入「有影」等剪輯 App 使用。

精準的時間軸
・每個字都對齊聲音，而不是整句平均推算
・字幕出現與消失的時間，跟說話一致

自然的斷行
・使用中研院 CKIP 斷詞，詞語不會被拆成兩行
・建議每行最多 6 個字，超過時以紅字提示；上限可自行調整

台灣用語
・語音由 OpenAI GPT Transcribe 轉為文字，並針對台灣用語修正
・詞彙表：加入專有名詞，或常見錯字與正確寫法，逐字稿會自動更正

好校對
・逐段播放、修改文字
・一鍵合併兩段字幕，或在兩行之間分成兩段

匯出
・匯出標準 SRT 字幕檔，可匯入大多數剪輯 App

隱私與費用
・不需帳號，沒有開發者的伺服器
・影片畫面不會離開你的 iPhone；只有音訊會使用你自己的 OpenAI API 金鑰送去轉文字
・時間軸與斷行模型在 iPhone 上執行（首次使用需下載約 1.6 GB，建議使用 Wi‑Fi）
・轉文字費用由你的 OpenAI 帳號支付，每分鐘約 NT$0.19

**關鍵字 Keywords** (93/100 bytes; words already in the name are left out, since Apple indexes the name too)
SRT,逐字稿,上字幕,華語,台灣,剪輯,斷行,語音轉文字,聽打,subtitles,captions

**此版本的新增內容 What's new**
Not shown for a first version.

---

## App Store Connect answers

- **Category:** Photo & Video (primary). Secondary: Productivity.
- **Price:** Free. No in-app purchases.
- **Age rating:** "None" / "No" to every question → 4+.
- **App Privacy:** not "Data Not Collected" this time, because audio goes to OpenAI. Declare:
  - **Audio Data** → used for **App Functionality** → **not linked** to the user's identity → **not used for tracking**.
  - Nothing else. No analytics, crash reporting SDK, account or developer server.
  Apple counts data a third party receives, and OpenAI may keep API requests for up to 30 days for abuse monitoring, so declaring it is the safe answer.
- **Export compliance:** already answered in the build (`ITSAppUsesNonExemptEncryption` = NO).
- **Content rights** ("contains, shows or accesses third-party content?") → Yes: on-device models downloaded from Hugging Face. CKIP Transformers by CKIP Lab, Academia Sinica (GPL-3.0); wav2vec2-large-xlsr-53-chinese-zh-cn by Jonatas Grosman (Apache-2.0). Credited in 使用說明 → 關於.
- **Copyright line:** `© 2026 Trista Bear`, the same as 有影.
- **Support URL / Privacy Policy URL:** the two pages from "Before you submit".
- **Sign-in required:** No (there are no accounts). The OpenAI key goes in the Notes instead.
- **Version release:** "Manually release this version", so you choose the day.

### GPL note

The CKIP models are GPL-3.0. They aren't inside the App Store download: the app fetches them from `huggingface.co/tristabear/siong-ho`, where the licence and source links sit next to them, and the app's own code is public on GitHub. That keeps the App Store's terms and the GPL apart. This is a practical reading, not legal advice.

---

## Notes for App Review (paste into App Review Information → Notes)

```
Thank you for reviewing 上好 siōng-hó.

WHAT IT DOES
上好 makes subtitles (.srt files) for Taiwanese Mandarin videos. The user edits a video in another app, opens it here, and gets a transcript with word-level timing and natural line breaks, which they proofread and export as SRT to import into a video editor.

OPENAI KEY (no account or login)
Transcription uses the user's own OpenAI API key, entered on first launch. For review, please paste this key on the "設定 API 金鑰" screen:
<paste the App Review key here>
The key is stored only in the device keychain. Before saving, the app asks the user to agree that the video's audio is sent to OpenAI for transcription.

FIRST RUN
1. Tap 設定 API 金鑰, paste the key, tap 同意並儲存.
2. The app downloads its on-device models (about 1.6 GB, once). Please use Wi-Fi; it takes 1-3 minutes.
3. Tap 新增字幕 → 從照片選擇 or 從檔案選擇 and pick a video with Mandarin speech. A sample video: <link>
4. Processing takes about 10-30 seconds per minute of video. Keep the app open.
5. The editor opens. Edit text, tap 合併 between two captions to merge them, then tap the share button to export the .srt file.

PRIVACY
Only audio is sent, directly from the device to OpenAI, using the user's key. Video frames, timing, line breaks, projects and the glossary stay on the device. There is no developer server and no analytics.
```

---

## Privacy policy (for the privacy page)

**上好 siōng-hó 隱私權政策**

上好不需帳號，也沒有開發者的伺服器。開發者不會收到你的任何資料。

- **影片：** 影片畫面不會離開你的 iPhone。
- **音訊：** 新增字幕時，影片的音訊會使用你自己的 OpenAI API 金鑰，從 iPhone 直接傳送至 OpenAI 轉為文字。OpenAI 如何處理這些資料，請參閱 [OpenAI 隱私權政策](https://openai.com/policies/privacy-policy)。
- **API 金鑰：** 只儲存在這部 iPhone 的鑰匙圈中，不會傳送給開發者，也不會同步到其他裝置。
- **專案與詞彙：** 只儲存在這部 iPhone 上。刪除 App 即會一併刪除。
- **模型下載：** 首次使用時，App 會從 Hugging Face 下載辨識模型。下載過程不會傳送你的任何資料。
- **分析與追蹤：** 上好不使用任何分析、廣告或追蹤工具。

如有疑問，請來信：<your support email>

---

## Submitting, step by step

1. App Store Connect → 上好 → **App Information**: name, subtitle, category, content rights, age rating, copyright.
2. **Pricing and Availability:** Free; all countries, or only Taiwan if you prefer.
3. **App Privacy:** the answers above, plus the privacy policy URL.
4. **iOS App → 1.0 Prepare for Submission:** screenshots, promotional text, description, keywords, support URL.
5. **Build:** pick 1.0 (1), the TestFlight build.
6. **App Review Information:** contact details, sign-in not required, the notes above with the key and sample link pasted in. Optionally attach a short screen recording of the steps; 有影 was asked for one.
7. **Version Release:** manual.
8. **Add for Review**, then **Submit to App Review**. Review usually takes 1 to 3 days; Apple emails the result.
