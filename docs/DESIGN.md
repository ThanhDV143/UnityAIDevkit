# UnityAIDevkit — Design

> Trạng thái: **v0.1.0 đã triển khai**, đang test trên máy dev. Tổng hợp từ buổi brainstorm ngày 2026-11-30.

## 1. Mục tiêu

Một script PowerShell cài đặt, cập nhật và gỡ bỏ bộ công cụ AI để code Unity trên **máy Windows mới**, với giao diện làm việc chính là **T3 Code desktop** (thay cho Codex app, Claude Desktop, Antigravity IDE).

Agent dùng chính: **Claude Code**, **Codex**, **Antigravity** (Antigravity do T3 tự quản lý runtime). Thỉnh thoảng dùng API OpenAI/Anthropic qua provider instance của T3.

### Ngoài phạm vi

- Cài Unity Hub, Unity Editor, VS Code, Claude Desktop, Codex app, Antigravity IDE.
- Cài package `com.coplaydev.unity-mcp` vào project Unity (người dùng tự cài).
- Đăng nhập agent, nhập API key hay token. Script không bao giờ chạm vào thông tin xác thực.
- Index CodeGraph cho từng project (`codegraph init` là việc của người dùng).
- Chế độ dòng lệnh không tương tác (không có subcommand hay flag).

## 2. Cách khởi chạy

```powershell
irm https://raw.githubusercontent.com/ThanhDV143/UnityAIDevkit/main/install.ps1 | iex
```

Repo để public. Mỗi lần chạy lệnh này sẽ tải bản mới nhất của nhánh `main` rồi mở menu (chuyển sang tag release khi dự án ổn định).

### Hai tầng

**Tầng 1 — `install.ps1` (bootstrap, càng mỏng càng tốt)**
1. Kiểm tra PowerShell ≥ 5.1, bật TLS 1.2.
2. Tải zip của repo từ GitHub về `%LOCALAPPDATA%\UnityAIDevkit\app` (không cần git).
3. Chạy `src\UnityAIDevkit.ps1` bằng `powershell -ExecutionPolicy Bypass` (chỉ cho tiến trình đó).

**Tầng 2 — `src\UnityAIDevkit.ps1` + module**: toàn bộ logic detect, cài, cấu hình, gỡ.

Tách hai tầng vì code chạy qua `iex` không có `$PSScriptRoot` và khó debug.

### Runtime

**Windows PowerShell 5.1** — bản duy nhất chắc chắn có sẵn trên Windows mới. Không dùng cú pháp của PowerShell 7 (`&&`, `??`, `?.`, ternary).

## 3. Giao diện

Menu tương tác kiểu console, bấm một phím để chọn (`[Console]::ReadKey`), không cần Enter.

```
 ____________________________________________________________

   UnityAIDevkit v0.1.0

   Git          [ OK ] 2.56.1      uv           [ OK ] 0.13.10
   T3 Code      [ -- ]             Claude Code  [ OK ] 2.1.332
   Codex CLI    [ OK ] 0.172.0     CodeGraph    [RESID]
 ____________________________________________________________

   [1] Install / Update all (recommended)
   [2] Install / Update components...
   [3] Configure T3 and telemetry
   [4] Sync guidelines, MCP, skills
   ______________________________________________

   [5] Check status (details)
   [6] Uninstall...
   [0] Exit
 ____________________________________________________________

   Choose a menu option [1,2,3,4,5,6,0] :
```

- Menu và thông báo bằng tiếng Anh.
- Đặt tiêu đề cửa sổ, tô màu trạng thái, xóa màn hình giữa các menu.
- Phần đầu menu detect lại sau mỗi thao tác.
- Menu con [2] và [6] là danh sách ô tick: bấm số để bật/tắt, Enter để chạy.
- Mọi thao tác theo cùng một luồng: **in kế hoạch → hỏi `Y/N` → chạy → in kết quả → `Press any key to return`**.

## 4. Detect

Mỗi component có hàm `Test` trả về một trạng thái:

| Trạng thái | Ý nghĩa | Khi Install/Update |
|---|---|---|
| `--` Missing | Không có gì | Cài bản mới nhất |
| `OK` Installed | Có file chạy được, lấy được version | Cập nhật nếu có bản mới |
| `RESID` Residual | Còn config/thư mục nhưng không có file chạy được | Hỏi: dọn sạch rồi cài lại, hay cài và giữ config |

Thứ tự ưu tiên khi nhận biết:
1. Lệnh có trong PATH và chạy được `--version`.
2. App desktop (T3): registry Uninstall (HKCU/HKLM) hoặc `winget list`, rồi kiểm tra file exe có thật.
3. Thư mục config chỉ là dấu hiệu phụ: có config mà không có file chạy được → `RESID`.

Phần đầu menu **không gọi mạng** (mở nhanh). Việc tìm bản mới nhất chỉ chạy trong [1] và [2].

**Không có state file.** Install và Uninstall chỉ dựa vào kết quả detect, không phân biệt tool có sẵn từ trước hay do UnityAIDevkit cài.

## 5. Component

| # | Component | Install | Update | Uninstall (app) | Dữ liệu (mức 3) |
|---|---|---|---|---|---|
| 1 | Git | `winget install Git.Git` | `winget upgrade` | `winget uninstall` | — |
| 2 | uv / uvx | `irm https://astral.sh/uv/install.ps1 \| iex` | `uv self update` (bản mới nhất đọc từ GitHub Releases) | xóa `uv.exe`, `uvx.exe`, `uvw.exe` trong `~/.local/bin` và `%LOCALAPPDATA%\uv\uv-receipt.json`; giữ mục PATH `~/.local/bin` (Claude Code dùng chung) | `%LOCALAPPDATA%\uv` (cache, tool) |
| 3 | T3 Code desktop | `winget install T3Tools.T3Code` | `winget upgrade` | `winget uninstall` | `~/.t3` |
| 4 | Claude Code | `irm https://claude.ai/install.ps1 \| iex` | `claude update` | theo hướng dẫn gỡ của native installer (cần kiểm tra; tối thiểu xóa `~/.local/bin/claude.exe`) | `~/.claude`, `~/.claude.json` |
| 5 | Codex CLI | `irm https://chatgpt.com/codex/install.ps1 \| iex` | chạy lại installer (bản mới nhất đọc từ `releases.openai.com/codex/channels/latest`) | xóa junction `%LOCALAPPDATA%\Programs\OpenAI\Codex\bin`, `~/.codex/packages/standalone` và mục PATH | `~/.codex` |
| 6 | CodeGraph | `irm https://raw.githubusercontent.com/colbymchenry/codegraph/main/install.ps1 \| iex` | `codegraph upgrade` | `codegraph uninstall --yes` | `~/.codegraph` |

Cấu hình đi kèm (do [3] và [4] đảm nhận, xem mục 7–9):

| Thành phần | Claude Code | Codex | Antigravity |
|---|:-:|:-:|:-:|
| Guideline | ✅ | ✅ | ✅ |
| CodeGraph MCP + hướng dẫn | ✅ | ✅ | ✅ |
| UnityMCP | ✅ | ✅ | ✅ |
| `unity-mcp-skill` | ✅ | ✅ | ✅ |
| Unity skills | plugin `unity-agent-plugin` | plugin `unity-agent-plugin` | chép từ `Unity-Technologies/skills` |

GitKraken CLI và Node.js nằm ngoài phạm vi (không component bắt buộc nào cần đến). Thêm sau nếu cần.

Antigravity CLI **không** cài riêng: T3 tự cài và quản lý runtime Antigravity (Settings → Providers).

### Thứ tự chạy

`Git → uv → Claude Code → Codex CLI → CodeGraph → T3 Code → Configure T3 → Sync`

### Lưu ý cho máy mới

- **winget**: kiểm tra đầu tiên; nếu thiếu hoặc lỗi (App Installer chưa cập nhật) thì dừng và hướng dẫn.
- **PATH**: sau mỗi lần cài, đọc lại PATH từ registry (Machine + User) vào tiến trình hiện tại, nếu không bước sau sẽ báo nhầm `Missing`.
- **Quyền admin**: script chạy bằng quyền user. Gói winget cần admin thì winget tự bật UAC cho riêng gói đó.
- **Tiến trình đang chạy**: trước khi update, kiểm tra T3, `claude`, `codex` có đang chạy không và nhắc đóng.
- **uv và Codex cài bằng winget (bản cũ của tool)**: nếu còn thư mục `WinGet\Packages\astral-sh.uv_*` hoặc `WinGet\Packages\OpenAI.Codex_*`, kế hoạch [1]/[2] ghi `reinstall (official installer)` dù version đã mới nhất. Script chạy installer chính thức trước; thành công mới `winget uninstall` (với Codex: xóa hard link `codex.exe` cũ trong thư mục gói trước), rồi dọn phần winget bỏ sót: symlink trong `WinGet\Links` trỏ vào thư mục gói, thư mục gói và mục PATH của nó. Installer lỗi thì bản winget vẫn giữ nguyên. Dữ liệu (`~/.codex`, `%LOCALAPPDATA%\uv`) không đổi. Uninstall cũng gỡ bản winget nếu còn. Gỡ bản winget lỗi (thường do tiến trình đang giữ file) thì lần chạy sau thử lại.

## 6. Hành động trong menu

### [1] Install / Update all
1. Detect + lấy bản mới nhất cho mọi component.
2. In kế hoạch:
   ```
   T3 Code       --      → install 0.1.13
   Claude Code   2.1.320 → update  2.1.332
   CodeGraph     1.6.6   → up to date
   Codex CLI     RESID   → ? (clean / keep config)
   ```
3. `Y/N`, chạy theo thứ tự ở mục 5.
4. Tự chạy **[3] Configure T3** và **[4] Sync**.
5. Detect lại, in bảng kết quả và lời nhắc sau cài đặt (mục 11).

### [2] Install / Update components
Như [1] nhưng chỉ với các component được tick (mặc định tick sẵn component chưa cài hoặc còn rác). Sau đó vẫn chạy Configure + Sync (idempotent, tự bỏ qua agent chưa có).

### [3] Configure T3
Xem mục 7.

### [4] Sync guidelines, MCP, skills
Xem mục 9, 10, 11. Chạy lại được bất kỳ lúc nào (idempotent).

Mỗi agent chỉ được cấu hình khi đã có mặt trên máy, nếu chưa thì bỏ qua và báo `n/a`:

| Agent | Điều kiện |
|---|---|
| Claude Code | `claude` có trong PATH |
| Codex | `codex` có trong PATH |
| Antigravity | Có profile T3 trong `~/.t3/userdata/providers/antigravity/*` (tạo ra khi Antigravity chạy lần đầu trong T3) |

### [5] Check status
Bảng chi tiết, không thay đổi gì: version, đường dẫn, và từng mục cấu hình (guideline block, MCP đã đăng ký, plugin, skill, biến môi trường telemetry, setting T3).

### [6] Uninstall
Xem mục 12.

## 7. Cấu hình T3

| Mục | Cách làm |
|---|---|
| Telemetry | Biến môi trường user `T3CODE_TELEMETRY_ENABLED=false` (cần khởi động lại T3) |
| Agent Feedback | `"agentFeedback": { "mode": "off" }` trong `~/.t3/userdata/settings.json` (mặc định đã là `off`, ghi rõ cho chắc) |
| T3 Connect | **Không làm gì.** Chỉ nhắc người dùng không đăng nhập T3 Connect. Không dùng managed policy |
| MCP | **Không dùng** `mcpServers` của T3. MCP đăng ký riêng vào từng agent (mục 9) |

Nguồn: `docs/user/telemetry.md`, `packages/contracts/src/settings.ts` của repo t3code.

Khi sửa `settings.json`: đọc JSON, chỉ đổi khóa cần thiết, giữ nguyên mọi khóa khác. Nếu file không phải JSON hợp lệ thì dừng và báo lỗi, không ghi đè (T3 sẽ chạy bằng setting mặc định khi file hỏng).

## 8. Telemetry

Chỉ tắt cho các tool phụ:

| Tool | Cách tắt |
|---|---|
| T3 Code | `T3CODE_TELEMETRY_ENABLED=false` (user env) |
| CodeGraph | `codegraph telemetry off` |
| Unity MCP server | `UNITY_MCP_DISABLE_TELEMETRY=1` (user env) |

**Không** dùng `DO_NOT_TRACK` hay `DISABLE_TELEMETRY`: hai biến này còn tác động Claude Code và các tool khác. Claude Code và Codex giữ nguyên.

## 9. MCP

Đăng ký riêng vào từng agent. Dùng đúng tên và định dạng mà Unity MCP tự ghi, để hai bên không ghi đè nhau.

**Profile Antigravity của T3:** T3 chạy Antigravity với `GEMINI_HOME` riêng cho mỗi provider instance: `~/.t3/userdata/providers/antigravity/<sha256(instanceId)>` (instance mặc định `antigravity`). Mỗi lần khởi chạy, T3 link `~/.gemini/config/skills` và chép `~/.gemini/GEMINI.md` vào profile. MCP thì chỉ đọc từ `<profile T3>/config/mcp_config.json`, nên installer ghi MCP vào mọi profile tìm thấy. Khi file này có MCP server, T3 không dùng Antigravity để tạo văn bản phụ (tiêu đề thread, commit message).

### UnityMCP (HTTP, `http://127.0.0.1:8080/mcp`)

| Agent | Lệnh / file | Tên |
|---|---|---|
| Claude Code | `claude mcp add -s user -t http UnityMCP http://127.0.0.1:8080/mcp` | `UnityMCP` |
| Codex | `codex mcp add unityMCP --url http://127.0.0.1:8080/mcp` | `unityMCP` |
| Antigravity | `<profile T3>/config/mcp_config.json` → `mcpServers.unityMCP.serverUrl` | `unityMCP` |

**Vì sao giữ tên `UnityMCP` cho Claude:** mỗi lần mở Editor, Unity MCP chạy `StartupConfigRewrite`, đọc cả phạm vi user trong `~/.claude.json`. Thấy `UnityMCP` kiểu `http` khớp transport thì coi là đã cấu hình và bỏ qua. Unity chỉ xóa cả 3 phạm vi rồi ghi lại khi:
- transport không khớp (project đặt stdio),
- đăng ký stdio lệch version package,
- người dùng bấm Configure / Unregister / Configure All cho Claude Code.

Vì vậy:
- Sync **dọn các đăng ký `UnityMCP`/`unityMCP` cũ kiểu stdio** ở phạm vi local trong `~/.claude.json`.
- Check status báo thiếu nếu Unity lỡ xóa; Sync đăng ký lại.
- Lời nhắc sau cài: trong Unity chọn transport **HTTP** và không bấm Configure cho Claude Code.

Nguồn: `MCPForUnity/Editor/Services/StartupConfigRewrite.cs`, `MCPForUnity/Editor/Clients/McpClientConfiguratorBase.cs`.

### CodeGraph

Giao cho installer của CodeGraph:

```powershell
codegraph install --yes --target=claude,codex
codegraph telemetry off
```

Lệnh này ghi MCP, prompt hook và khối `<!-- CODEGRAPH_START/END -->` vào file guideline của từng agent.

Antigravity không dùng `--target=antigravity` vì target này luôn ghi vào `~/.gemini`. Installer tự ghi `mcpServers.codegraph` (`codegraph serve --mcp`) vào `<profile T3>/config/mcp_config.json`.

## 10. Skills và plugin

| Thành phần | Claude Code | Codex | Antigravity |
|---|---|---|---|
| Unity agent plugin | `claude plugin marketplace add https://github.com/Unity-Technologies/unity-agent-plugin.git` → `claude plugin install unity@unity-agent-plugin` | `codex plugin marketplace add https://github.com/Unity-Technologies/unity-agent-plugin.git` → `codex plugin add unity@unity-agent-plugin` | Không có plugin → chép thư mục skill từ `Unity-Technologies/skills` vào `~/.gemini/config/skills` |
| `unity-mcp-skill` | `~/.claude/skills/unity-mcp-skill` | `~/.codex/skills/unity-mcp-skill` | `~/.gemini/config/skills/unity-mcp-skill` |

- `unity-mcp-skill` lấy từ `.claude/skills/unity-mcp-skill` trong repo `CoplayDev/unity-mcp`, nhánh `main` (GitHub tree API + file raw, chỉ tải đúng thư mục đó). Unity skills cho Antigravity tải zip nhánh `main` của `Unity-Technologies/skills`.
- Mọi thư mục skill do UnityAIDevkit chép có file đánh dấu `.UnityAIDevkit`; Uninstall chỉ xóa thư mục có file này. Unity Editor cũng tự đồng bộ skill này cho Claude và Codex; hai bên ghi cùng nội dung nên không xung đột.
- Cập nhật plugin: `claude plugin update unity@unity-agent-plugin`, `codex plugin marketplace upgrade`.

## 11. Guidelines

### Nguồn

```
guidelines/
  global.md    ← 8 quy tắc chung hiện tại của người dùng (không gồm phần CodeGraph)
```

Không có quy tắc riêng cho Unity: hướng dẫn của server Unity MCP, `unity-mcp-skill` và plugin Unity đã đưa tới agent. Thêm quy tắc sau này = thêm file vào `guidelines/`.

### Cách ghi ra máy

Ghi một khối có đánh dấu vào 3 file:

| Agent | File |
|---|---|
| Claude Code | `~/.claude/CLAUDE.md` |
| Codex | `~/.codex/AGENTS.md` |
| Antigravity | `~/.gemini/GEMINI.md` |

```
<!-- UNITYAIDEVKIT_START -->
... nội dung guidelines/*.md ...
<!-- UNITYAIDEVKIT_END -->
```

- Chưa có khối → thêm vào cuối file. Đã có → thay nội dung khối.
- Mọi thứ ngoài khối (khối CodeGraph, ghi chú riêng) giữ nguyên.
- Máy đã có sẵn 8 quy tắc nằm ngoài khối: phát hiện đoạn trùng và hỏi có thay bằng khối UnityAIDevkit không.

## 12. Uninstall

Menu [6] có 3 mức, kèm danh sách ô tick component:

| Mức | Làm gì |
|---|---|
| 1. Gỡ cấu hình | Xóa khối `UNITYAIDEVKIT`, MCP `UnityMCP`/`unityMCP`, Unity plugin, `unity-mcp-skill`, Unity skills của Antigravity, biến môi trường telemetry, `codegraph uninstall --keep-cli`. App giữ nguyên |
| 2. Gỡ app **(mặc định)** | Mức 1 + gỡ app theo cột Uninstall ở mục 5. Giữ dữ liệu (lịch sử chat, đăng nhập, config) |
| 3. Gỡ app + xóa dữ liệu | Mức 2 + xóa thư mục ở cột Dữ liệu. In danh sách thư mục kèm dung lượng, bắt gõ `DELETE` để xác nhận |

Không đụng tới `.codegraph/` trong từng project (dùng `codegraph uninit`).

## 13. An toàn và độ tin cậy

- **Không xử lý thông tin xác thực.** Đăng nhập Claude, Codex, Antigravity do người dùng làm trong T3 hoặc CLI.
- **Backup trước khi sửa**: mọi file config bị sửa được chép vào `%LOCALAPPDATA%\UnityAIDevkit\backups\<timestamp>\`.
- **Ưu tiên lệnh của tool** (`claude mcp add`, `codex plugin add`, `codegraph install`…) thay vì sửa file trực tiếp. Chỉ sửa file khi tool không có lệnh (Antigravity `mcp_config.json`, T3 `settings.json`, file guideline).
- **Idempotent**: chạy lại nhiều lần cho cùng kết quả.
- **Ghi file UTF-8 không BOM** (`[IO.File]::WriteAllText` với `UTF8Encoding($false)`); PowerShell 5.1 `Set-Content -Encoding UTF8` ghi BOM.
- **JSON trên PS 5.1**: `ConvertTo-Json -Depth 32` để không cắt cấu trúc lồng; giữ mọi khóa không liên quan.
- **Log**: mỗi lần chạy ghi `%LOCALAPPDATA%\UnityAIDevkit\logs\<timestamp>.log`; khi lỗi, menu in đường dẫn file log.
- **Tải từ nguồn cố định**: chỉ tải từ các URL khai báo trong script (GitHub repo của dự án và của từng tool, winget).

## 14. Cấu trúc repo

```
install.ps1                 bootstrap (tải zip repo, mở menu)
src/
  UnityAIDevkit.ps1              entry: menu, Install/Update, Status, Uninstall
  Components.ps1            6 component (Git, uv, Claude Code, Codex CLI, CodeGraph, T3 Code)
  Config.ps1                T3 + telemetry, guidelines, MCP, plugin, skills
  lib/
    Core.ps1                output, lệnh native, biến môi trường, PATH, version, winget
    Files.ps1               UTF-8 không BOM, backup, JSON, khối marker, tải từ GitHub
    Ui.ps1                  đọc phím, Y/N, checkbox list, màu trạng thái
guidelines/
  global.md
docs/
  DESIGN.md
```

Mỗi component là một hashtable cùng giao diện:
`Id`, `Name`, `Test` (→ trạng thái + version), `Latest` (→ version mới nhất hoặc `$null`), `Install`, `Update`, `Uninstall`, `DataPaths`, `Processes`.

Mọi file `.ps1` chỉ dùng ký tự ASCII: PowerShell 5.1 đọc file không BOM theo bảng mã ANSI.

Đọc JSON bằng `JavaScriptSerializer` thay vì `ConvertFrom-Json`: trên PS 5.1, `ConvertFrom-Json` lỗi với `~/.claude.json` vì file này có thể chứa hai khóa chỉ khác hoa/thường (`D:/x` và `d:/x`). Không bao giờ ghi trực tiếp `~/.claude.json` (Claude Code đang ghi nó liên tục): mọi thay đổi đi qua lệnh `claude mcp`.

## 15. Lời nhắc sau khi cài

1. Mở T3 Code → Settings → Providers: đăng nhập Claude, Codex; bật Antigravity, cài managed runtime và đăng nhập Google.
2. Không đăng nhập T3 Connect.
3. Khởi động lại T3 để nhận biến môi trường telemetry.
4. Với mỗi project Unity: cài package `com.coplaydev.unity-mcp`, chọn transport **HTTP**, không bấm Configure cho Claude Code.
5. Chạy `codegraph init` trong project muốn index.

## 16. Chưa kiểm chứng

| Câu hỏi | Cách kiểm tra khi triển khai |
|---|---|
| Claude trong T3 có nhận MCP phạm vi user không? (đọc code: có, trừ instance dùng `CLAUDE_CONFIG_DIR` riêng) | Mở thread Claude trong T3, hỏi danh sách MCP tool |
| Cách gỡ chuẩn của Claude Code bản native installer trên Windows | Đọc tài liệu Claude Code trước khi viết `Claude.ps1` |

## 17. Tham khảo

- T3 Code — https://github.com/pingdotgg/t3code (`docs/user/install.md`, `telemetry.md`, `tools.md`, `providers-*.md`)
- CodeGraph — https://github.com/colbymchenry/codegraph
- MCP for Unity — https://github.com/CoplayDev/unity-mcp
- Unity skills — https://github.com/Unity-Technologies/skills
- Unity agent plugin — https://github.com/Unity-Technologies/unity-agent-plugin
