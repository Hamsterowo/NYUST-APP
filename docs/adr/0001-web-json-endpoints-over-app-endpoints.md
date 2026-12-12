# 網頁 JSON 端點優先於 App 端點

把爬蟲換成 JSON 時，同一份資料若網站本身有網頁 JSON 端點、官方 App 也有 App 端點，**優先用網頁 JSON 端點**，找不到才用 App 端點。原因是網頁 JSON 端點跟爬蟲一樣使用網頁登入的 cookie，換掉爬蟲不必改變驗證方式：登入流程、背景成績通知、離線時保留 session 的規則（見 [CLAUDE.md 的「Offline handling & session resilience」](../../CLAUDE.md#offline-handling--session-resilience)）都維持原樣。

## Considered Options

- **App 端點優先**：App 端點有反編譯出來的完整文件（`docs/mobile_api.md`），格式穩定、免驗證碼。沒選它，是因為功能一旦改走 App 端點，就要依賴應用程式憑證；它約 90 天到期、沒有 refresh token，只能重新 App 登入換新。背景成績通知無法跳出密碼輸入框，到期就會靜默停止。而且資料來源會分裂成兩種驗證方式，session 過期的判斷也要做兩套。

## Consequences

- WebNewCAS / eStudent 是 ASP.NET WebForms，網頁 JSON 端點可能不多，實際上會有一部分功能落到 App 端點，或保留爬蟲。
- 若日後決定全面改走 App 登入（拿掉驗證碼），這份決定要重新檢討，屆時網頁 JSON 端點也要一併換掉。
