# 爬蟲 → JSON 端點遷移計畫

> 狀態：**規劃中**（2026-12-06）。產出自 2026-12-06 的 grill-with-docs 規劃對話。
> 用詞以 [`CONTEXT.md`](../CONTEXT.md) 為準；「為什麼網頁 JSON 端點優先」見 [ADR 0001](adr/0001-web-json-endpoints-over-app-endpoints.md)。

---

## 目標

把解析 HTML 的**爬蟲**換成直接呼叫 **JSON 端點**。不改登入方式：網頁登入（驗證碼 → cookie）照舊，背景成績通知、離線處理（[CLAUDE.md 的「Offline handling & session resilience」](../CLAUDE.md#offline-handling--session-resilience)）的行為都不變。

**不在範圍內**

- 已經走 App 端點的功能（在學證明 `GetYunReport`）維持原樣。
- 網頁登入本身（`SsoScraper`）不換：它是取得 cookie 的唯一途徑，網頁 JSON 端點也靠這個 cookie。
- 行事曆的國定假日資料（`cdn.jsdelivr.net/gh/ruyut/TaiwanCalendar`）本來就是 JSON，不動。
- 不新增功能、不改畫面。使用者唯一可能看到的變化，是 JSON 少了某些欄位（見「欄位缺口」）。

---

## 決策總表

| # | 決策 | 結論 |
|---|---|---|
| 1 | 兩種 JSON 都有時用哪個 | **網頁 JSON 端點優先**，找不到才用 App 端點（ADR 0001） |
| 2 | 兩邊都沒有 JSON 的功能 | **刻意保留的爬蟲**，在本文件明確列出 |
| 3 | 舊爬蟲去留 | 換掉的那個 PR **同時刪除**該爬蟲；要退回就 revert 該 PR |
| 4 | 交付方式 | 一個功能一條分支、一個 PR |
| 5 | 分支命名 | 不用 `claude/` 開頭；掃描 `docs/web-api-scan`，替換 `feat/web-api-<功能>` |
| 6 | 欄位缺口 | 每個缺少的欄位都在該功能的 PR 裡停下來問，不先定通則 |
| 7 | 換來源後的假成績通知 | 新來源**第一次**抓到資料時只更新快取、不發通知 |
| 8 | 替換順序 | 由簡到繁：缺曠 → 個人資料 → 行事曆 → 課表 → 成績 → 畢業審查 |
| 9 | 掃描範圍 | 所有爬蟲用到的頁面 |
| 10 | 掃描時機 | 先一次掃完、寫成 `docs/web_api.md`，再切 issue |
| 11 | 原始流量紀錄 | 只放 repo 外（scratchpad）；repo 只收整理過的文件 |
| 12 | 測試資料 | 從真實回應挑出、改成假資料放 `test/fixtures/`；PR 審查逐檔查個資 |
| 13 | 文件與執行 | 本總計畫 + 階段一完成後切 GitHub issue |

---

## 現況盤點

| 功能 | 爬蟲 | 目前爬的頁面 | 備援候選（App 端點，見 [`mobile_api.md`](mobile_api.md)） |
|---|---|---|---|
| 缺曠 | `AbsentScraper` | `WebASXASG/StudAbsentApp/DeepQry/StudAbsentAppDeepQry.aspx` | `GetStudAbsent` |
| 個人資料 | `InfoScraper` | `eStudent/EStud/Default.aspx`、`eStudent/EStud/StudInfo.aspx` | `GetUserProperties`、`GetUserPhoto` |
| 行事曆 | `CalendarScraper` | `events.yuntech.edu.tw/?y=…&view=YunTech`（公開，不需登入） | `GetEvents`、`GetHolidayDates` |
| 課表 | `ScheduleScraper` | `WebNewCAS/StudentFile/Course/`、`WebNewCAS/Course/Plan/Query.aspx` | `GetStudCourseInfo`、`GetCourseInfo`、`GetAcadSeme` |
| 成績 | `GradesScraper` | `WebNewCAS/StudentFile/Score/StudScores.aspx`、`…/StudScoreRank.aspx`、`WebNewCAS/StudentFile/Course/` | `GetStudSeme`、`GetStudSemeScore`、`GetStudCourseScore`、`GetSemeRankList` |
| 畢業審查 | `GraduationScraper` | `WebNewCAS/Graduation/Score/StudGradCour.aspx`、`…/StudScores.aspx` | **無** |

**風險：** WebNewCAS / eStudent 是 ASP.NET WebForms，很多頁面可能只有 HTML postback，沒有 JSON。階段一的掃描結果可能是「多數功能落到 App 端點或刻意保留的爬蟲」。這是預期中的結果之一，不算失敗。

---

## 階段一：掃描（分支 `docs/web-api-scan`）

**工具：** `reverse-api-engineer`（已安裝於 `~/.local/bin`）。它開瀏覽器操作網站，同時錄下網路流量。

**步驟**

1. 每個功能各錄一次：開瀏覽器 → **使用者本人**完成網頁登入（驗證碼、密碼都由使用者輸入，Claude 不代填）→ 走到上表的頁面，並操作頁面上的切換（學期下拉、分頁等），讓 postback 也被錄到。
2. 原始流量存在 scratchpad，**不進 repo**。裡面有 cookie、學號、真實成績。
3. 從流量中找出回應是 JSON 的請求，記錄：URL、method、必要的 header / cookie / 表單欄位（含 `__VIEWSTATE` 這類 WebForms 欄位是否必要）、回應欄位、session 過期時的回應長什麼樣子。
4. 寫成 `docs/web_api.md`，格式比照 `mobile_api.md` 的端點目錄。**文件內不得出現任何真實個資**。
5. 為每個功能下結論，填進下方「來源決定表」。

**產出：** `docs/web_api.md` + 本文件的來源決定表填好。這一階段開一個 PR。

### 來源決定表（階段一完成後填）

| 功能 | 決定來源 | 端點 | 欄位缺口 |
|---|---|---|---|
| 缺曠 | 待掃描 | | |
| 個人資料 | 待掃描 | | |
| 行事曆 | 待掃描 | | |
| 課表 | 待掃描 | | |
| 成績 | 待掃描 | | |
| 畢業審查 | 待掃描 | | |

「決定來源」只能填三種：**網頁 JSON 端點** / **App 端點** / **刻意保留的爬蟲**。

**選到 App 端點時要注意：** 該功能改用應用程式憑證（約 90 天效期，只能重新 App 登入換新）。如果是成績，背景成績通知也會跟著依賴它，要在那張 issue 裡另外處理過期的情況。

---

## 階段二：逐一替換（每功能一條 `feat/web-api-<功能>`）

順序：缺曠 → 個人資料 → 行事曆 → 課表 → 成績 → 畢業審查。成績牽涉背景通知，放在共用基礎穩定後才做。

來源是「刻意保留的爬蟲」的功能跳過，不開分支。

### 每個 PR 的檢查清單

- [ ] 新的資料取得程式取代舊爬蟲，**舊爬蟲在同一個 PR 刪除**（含 `ApiService` facade 裡的對應呼叫）。
- [ ] 回傳的錯誤契約跟現在一樣能區分 `network_error` / `session_expired` / `error`（見[錯誤處理改善計畫](error-handling-improvement-plan.md)）。**session 過期時，網頁 JSON 端點通常會被導到登入頁，拿到的是 HTML 而不是 JSON**：要把這種情況判成 `session_expired`，不能判成解析錯誤。
- [ ] 欄位缺口：新來源少了畫面上有的欄位 → **停下來問**，不自行刪欄位或補爬蟲。
- [ ] 新來源第一次抓到資料時只更新快取、不發成績通知（只有成績、會進背景比對的資料需要）。
- [ ] Demo 模式：`MockData` 回傳的是領域模型，原則上不用改；確認 demo 帳號登入後畫面正常。
- [ ] 測試：`test/fixtures/` 放假資料化的真實回應，**審查時逐檔確認沒有真實學號、姓名、成績**。
- [ ] `CLAUDE.md` 的 Architecture 段落裡的 scraper 清單同步更新。
- [ ] `dart format .`、`flutter analyze` 通過。
- [ ] 依專案習慣一張票一停：列出可測項目，等使用者確認後才 commit、繼續下一張。

---

## 結束狀態

- 所有能換的功能都改用 JSON 端點，對應爬蟲已刪除。
- 「刻意保留的爬蟲」在來源決定表裡列得清清楚楚；若一個都沒剩，連 `BaseScraper` 的 HTML 解析工具也一併移除（`SsoScraper` 的網頁登入除外）。
- `docs/web_api.md` 記錄所有用到的網頁 JSON 端點。
