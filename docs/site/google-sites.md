# Support and privacy pages on Google Sites

App Store Connect needs a **Support URL** and a **Privacy Policy URL**. Same set-up as 有影's (`~/code/uiann/docs/site/google-sites.md`).

## Steps

1. Sign in to Google with **tristabear.dev@gmail.com**.
2. **sites.google.com** → **Blank site**.
3. Site name: `siōng-hó`. Page title (the banner): `上好 siōng-hó`.
4. **Home = Support page:** paste the support text below. Set each line marked ▸ to **Heading**, then delete the ▸.
5. **Pages → +**, name it `Privacy`, paste the privacy text, set the ▸ lines to headings.
6. **Publish:** web address `siong-ho`, "Who can view" = **Anyone**.
7. Check both pages in a private window, then put the addresses into `docs/app-store/listing.md` and App Store Connect:
   - Support: `https://sites.google.com/view/siong-ho`
   - Privacy: `https://sites.google.com/view/siong-ho/privacy`

If what the app says about privacy changes (the consent text, 設定 → 隱私), update the privacy page to match.

---

## Support page text (paste on Home)

```
▸ 上好 siōng-hó
上好的字幕工具：精準上好台灣華語字幕

▸ 聯絡我們
有問題、建議或發現錯誤，請寫信到 tristabear.dev@gmail.com。可以的話，請附上 iPhone 型號、iOS 版本和上好的版本（在 App 的「設定」最下面）。

▸ 常見問題
上好要付費嗎？
App 本身免費。轉文字使用你自己的 OpenAI API 金鑰，費用由你的 OpenAI 帳號支付，每分鐘影片約 NT$0.19。

怎麼取得 OpenAI API 金鑰？
在 App 的「設定 API 金鑰」畫面點「前往 OpenAI 金鑰頁面」，登入 OpenAI 後建立金鑰，複製以「sk-」開頭的金鑰貼回上好。帳戶需要先儲值才能使用。

我的影片會被上傳嗎？
影片畫面不會離開你的 iPhone。新增字幕時，只有音訊會使用你的金鑰直接送到 OpenAI 轉為文字。上好沒有自己的伺服器。

為什麼第一次要下載 1.6 GB？
時間軸與斷行的模型在 iPhone 上執行，只需下載一次。建議使用 Wi‑Fi，下載期間請保持 App 開啟。不需要時，可以在「設定」刪除模型。

字幕的時間對不上影片？
請先在剪輯 App 完成剪輯，再用剪好的影片新增字幕。如果之後又改了剪輯，請重新新增字幕。

專有名詞或人名老是寫錯？
點首頁右上角的「字」打開詞彙表，加入正確的寫法；也可以填入常見錯字，逐字稿會自動更正。

處理到一半停了？
處理完成前，請不要關閉 App 或切換到其他 App。如果還是失敗，請再試一次，或寫信告訴我們。

怎麼把字幕放進剪輯 App？
在編輯畫面點分享按鈕匯出 SRT 檔，存到「檔案」或直接分享到剪輯 App，再在剪輯 App 匯入字幕，例如「有影」。

▸ siōng-hó
Accurate subtitles for Taiwanese Mandarin videos, exported as SRT.

▸ Contact
For questions, ideas or bugs, email tristabear.dev@gmail.com. If you can, include your iPhone model, iOS version and the app version (at the bottom of the app's Settings).

▸ Common questions
Does it cost anything?
The app is free. Transcription uses your own OpenAI API key and is billed to your OpenAI account, about US$0.006 per minute of video.

How do I get an OpenAI API key?
On the app's key screen, tap the link to OpenAI's key page, sign in, create a key and paste the key starting with "sk-" back into the app. Your OpenAI account needs credit first.

Are my videos uploaded?
Video frames never leave your iPhone. When you make subtitles, only the audio is sent, directly to OpenAI with your key, to be transcribed. The app has no server of its own.

Why is there a 1.6 GB download?
The timing and line-break models run on your iPhone and are downloaded once. Wi-Fi is recommended; keep the app open while it downloads. You can delete the models in Settings.

The subtitle timing doesn't match my video?
Finish editing the video first, then make subtitles from the edited video. If you change the edit afterwards, make the subtitles again.

Names or terms keep coming out wrong?
Tap 字 at the top right of Home to open the glossary and add the correct spelling, or a common mistake and its fix. Transcripts are corrected automatically.

Processing stopped halfway?
Keep the app open and in front until it finishes. If it still fails, try again or email us.

How do I get the subtitles into my editing app?
In the editor, tap Share to export the SRT file, save it to Files or share it to your editing app, then import it there.
```

## Privacy page text (paste on Privacy)

```
▸ 上好 siōng-hó 隱私權政策
生效日期：2026 年 12 月 18 日

▸ 簡單說
上好沒有帳號，也沒有開發者的伺服器，開發者不會收到你的任何資料。影片畫面留在你的 iPhone；新增字幕時，只有音訊會使用你自己的 OpenAI API 金鑰，直接送到 OpenAI 轉為文字。

▸ 傳送到 OpenAI 的資料
・每次新增字幕時，影片的音訊會從你的 iPhone 直接傳送到 OpenAI 轉為文字，並帶上你在詞彙表填寫的詞彙，幫助辨識。
・第一次使用前，App 會請你同意這件事。
・這些資料由 OpenAI 依照 OpenAI 的政策處理：https://openai.com/policies/privacy-policy
・影片畫面不會被傳送。

▸ 留在 iPhone 上的資料
・API 金鑰：只儲存在這部 iPhone 的鑰匙圈中，不會傳送給開發者，也不會同步到其他裝置。可以隨時在「設定」更換或清除。
・專案、逐字稿、時間軸與詞彙表：只儲存在這部 iPhone 上，刪除 App 即會一併刪除。
・時間軸與斷行：由 iPhone 上的模型處理，不會送出。

▸ 模型下載
第一次使用時，上好會從 Hugging Face 下載辨識模型。下載只是取得檔案，不會傳送你的任何資料。

▸ 權限
・照片：只讀取你挑選的影片，用來新增字幕。
你可以隨時在 iPhone 的「設定」裡變更這個權限。

▸ 第三方
上好不使用任何分析、廣告或追蹤服務。除了上面說明、由你的金鑰送到 OpenAI 的音訊之外，不和任何人分享資料。

▸ 兒童
上好不收集任何人的資料，包括兒童。

▸ 政策更新
如果這份政策有修改，會在這裡更新生效日期，並在 App 更新說明裡告訴你。

▸ 聯絡我們
對這份政策有疑問，請寫信到：tristabear.dev@gmail.com

▸ siōng-hó Privacy Policy
Effective date: December 18, 2026

▸ In short
siōng-hó has no accounts and no developer server, and the developer receives none of your data. Your video frames stay on your iPhone. When you make subtitles, only the audio is sent, directly to OpenAI using your own OpenAI API key, to be transcribed.

▸ Data sent to OpenAI
・Each time you make subtitles, the video's audio is sent from your iPhone directly to OpenAI for transcription, together with the terms in your glossary to help recognition.
・The app asks for your agreement before the first use.
・OpenAI handles this data under its own policy: https://openai.com/policies/privacy-policy
・Video frames are never sent.

▸ Data that stays on your iPhone
・API key: stored only in this iPhone's keychain. It is never sent to the developer or synced to other devices. You can change or clear it in Settings at any time.
・Projects, transcripts, timing and glossary: stored only on this iPhone and deleted when you delete the app.
・Timing and line breaks: worked out by models on your iPhone and never sent.

▸ Model download
On first use, the app downloads its recognition models from Hugging Face. This only fetches files; none of your data is sent.

▸ Permissions
・Photos: only to read the videos you pick, to make subtitles.
You can change this permission at any time in the iPhone Settings app.

▸ Third parties
siōng-hó uses no analytics, advertising or tracking services, and shares no data with anyone except the audio sent to OpenAI with your key, as described above.

▸ Children
siōng-hó collects no data from anyone, including children.

▸ Changes
If this policy changes, the effective date here will be updated and the change mentioned in the app's update notes.

▸ Contact
Questions about this policy: tristabear.dev@gmail.com
```
