# RunningHub 工作流智驾

接手开发请先看 [开发任务](开发任务.md)。文档包含 Windows 环境准备、17 条原版命令对照、待办优先级与验收步骤。

在 Chrome 侧栏控制 RunningHub 和 RunComfy 的 ComfyUI 工作流。当前为 v0.29.0 创作预览版。源码在 `Chrome扩展/`，使用 Manifest V3，JavaScript、HTML、CSS 可直接编辑，无构建步骤。无需本地部署 ComfyUI。

v0.29.0 新增 RunComfy 专业模式。先用「导入 JSON」离线编辑副本，或在启动机器后授予可选站点权限。两站的画布和任务互相隔离。直连与内嵌编辑器已做隔离模拟，付费实例尚待验收。运行 `node runcomfy-test.mjs` 可复测，设置环境变量 `RC_MIGRATION` 可额外检查五份迁移文件。详见[使用说明](使用说明.md)。

v0.28.3 支持已核实人物标准图后的首镜补发。图片与视频分开记录次数，账单暂不可读时等待复查。

v0.28.2 增加长视频提交前等待、分镜参考图重传和按任务号找回已完成的原图。计划页可自动重连同一工作流的唯一可用标签。

v0.28.1 将人物标准图与分镜分批优化，按编号还原顺序。可选择让写作助手只补写校验未通过的项目。

v0.28.0 在专业模式自动识别整片需求。参考分镜可先用文生图生成共用人物标准图，再逐镜重绘并交接至视频画布。详见[使用说明](使用说明.md)。

v0.27.0 新增[参考分镜工作流](templates/AI影视分镜出图-智驾参考版.json)，用 13 个 ComfyUI 标准节点替换缺失的轩轩循环和写作组件。智驾负责逐镜执行和 PNG 核对。另加暂时不可读时的同工作流页面选择。可用 `node board-test.mjs` 离线验证。

v0.26.0 在长视频中增加「人物一致性优先」。固定人物描述，逐镜使用同一原图或各自的分镜图。支持分镜词导出、批量核对首帧和已拍片段本机对照，详见[使用说明](使用说明.md)。

v0.25.2 针对任务已经成功、节点进度仍停住的情况，按原页执行编号、可下载任务卡和新账单交叉核对，只取回原片。

v0.25.1 连续视频在排队返回空值、返回失败、响应失败、超时或 Failed to fetch 后，每轮等满 2 分钟再核对列表与账单。同一段最多补发 3 次，保留 v0.25.0 的使用次数。整批续拍的上限和例外见[续接稳定性清单](续接稳定性.md)。

v0.24.1 在视频提交前识别上传网络错误，重新核对后只重传相同 PNG。不会重发付费请求。

v0.24.0 长视频按已确认的任务编号自动取回视频。支持任务卡 MP4、编辑器原件及读取重试，新增 RunningHub 成片域名 rh-images-tos.xiaoyaoyou.com 的访问权限。

v0.23.0 在旧任务没有回执时弹窗询问是否强制生成。确认解除仅归档本机跟踪，提交前仍需单独确认。

v0.22.2 写作助手沿用连接设置中的 DeepSeek。画布风格为空、显示占位符或无法安全读取时，预览会说明仅发送计划文字。

v0.22.1 允许旧任务待核对时先优化并预览新计划，保留原回执。恢复生成前重新核对画布并单独确认。

v0.22.0 自动选画布固定使用「写作助手」，由插件通过 DeepSeek 优化最终提示词。写作画布只读。优化不完整时拦截整批生成。

v0.21.0 加入历史对话和「我的工作流」。在本机继续旧计划，或从 RunningHub 工作台打开已保存的工作流。

v0.20.6 让视频提示词同时包含场景和运镜，保留字幕独立编辑。任务号缺失时，核实未受理后可恢复原段预览。

v0.20.5 支持核对生成中的任务卡。已完成但尚未导入的长视频分段可从原标签页取回，预览后再采用。运行 node live-receipt-test.mjs 和 node long-test.mjs 验证。

v0.20.4 同步 H3 可见提示词编辑框。长视频可先试写一个提示词并还原，不上传或排队。运行 `node h3-editor-test.mjs` 验证。

v0.20.3 支持专业模式带一张参考图自动选画布。长视频拆分后按首帧和各段来源选择画布。运行 `node auto-reference-test.mjs` 验证。

v0.20.2 将整片预览移到最后一段下方。生成和本机拼接分别显示进度，可跳转到末尾查看剩余段数与费用。

v0.20.1 修复 H3 原始输入框已更新但结构化编辑器仍使用旧文案的同步问题。回退后再次核对原文与提交图。

v0.20.0 支持[长视频分段拍摄](使用说明.md#长视频分段拍摄)。连续拍摄、智能分镜和混合模式可按总时长拆分，按回执取回短片，再在本机拼接。运行 `node long-test.mjs` 验证。额外设置环境变量 `LONG_60=1` 可实测一分钟合成。

v0.19.1 增加 H3 原始提示词检查，修正分镜原图续做时的运镜与时长。

v0.19.0 支持「自动选画布」。输入文案与镜数，预览同站出图和视频页，确认后逐镜交接原图。支持仅出图。运行 `node automatic-test.mjs` 验证。详见[文案自动选画布](使用说明.md#文案自动选画布)。

v0.18.4 默认选中 DeepSeek。专业模式支持先输入、后选画布，确认发送前会列出首次读取的目标页。用 `node composer-test.mjs` 验证。

v0.18.3 在两种画布选择器中按站点和工作流编号折叠重复页。点「已打开 4 页」展开，选中状态按标签分别保留。用 `node picker-test.mjs` 验证两种模式。

v0.18.1 增加本机记住 DeepSeek 设置和延迟回执恢复。选项、清除与使用边界见[模型和经验库](使用说明.md#模型和经验库)。用 `node connection-test.mjs` 在临时目录完整重启浏览器验证。

v0.18.0 合并创作首页、联动推荐、可编辑草稿、选图与自动接力、本机作品库、回执恢复、分镜和本机剪辑。详见[从首页开始](使用说明.md#从首页开始)。新增 alarms 权限用于短期只读核对。生成和模型调用分别确认。线上无人值守与 Windows 真机仍待验收。

专业模式可根据连线识别正面提示词，在标准单图工作流中只授权这个字段，确认一次后完成写入、回读与单次生成。使用前请阅读[单图操作与算力说明](使用说明.md#自驾并生成一张)。真实环境的验收范围见[验证记录](验证记录.md)。

v0.11.0 增加「选工作流」。读取多个编辑器后，输入「先出图再做视频」即可在本地按连线匹配，按步骤选择页面和入口节点。已确认任务失败时可定位节点，部分显存不足的情况可预览调低批量。v0.11.0 已在 Mac Chrome 实测文生图、手动交接原图与图生视频。v0.11.1 补充同工作流跨页核对、任务账单入口、H3 采样器和素材兼容检查及分块修复预览，新增代码在隔离浏览器验收。

v0.11.2 增加 PNG 原图比对、交接恢复和重复提交保护。详见[素材和任务](使用说明.md#素材和任务)。

v0.12.0 增加「无人值守 · 文生图 → 图生视频」。按两页现有参数运行，最多各提交一次。需保持浏览器、侧栏和编辑器在线，缺少明确回执时停止。详见[两页接力](使用说明.md#无人值守两页接力)。

点击工具栏图标进入创作首页。右上角「专业模式」进入原版控制台，「手册」打开独立阅读页。支持关键词筛选、复制指令及打印整本。可在解压目录直接打开 [manual.html](Chrome扩展/manual.html)。获取本机最新版本请使用下方离线开发包，在线分支可能落后。

## 在 Windows 第二台电脑继续开发

在线仓库为 [zhujx0882/work-comfyui](https://github.com/zhujx0882/work-comfyui)。在 PowerShell 里可直接克隆。仓库公开，只提交可公开的源码、测试和说明，个人工作流、账号、密钥和诊断报告保留在本机。

```powershell
git clone https://github.com/zhujx0882/work-comfyui.git RunningHub-Copilot
Set-Location .\RunningHub-Copilot
git switch -c windows-dev
node structure-test.mjs
```

需要离线交接时可用以下步骤。

1. 将 `RunningHub-Copilot-0.26.0.bundle` 复制到 Windows 的下载目录，安装 Git for Windows。若收到开发交接 ZIP，先解压得到 bundle。打开 PowerShell，在文件所在目录执行以下命令。

```powershell
git clone -b main .\RunningHub-Copilot-0.26.0.bundle RunningHub-Copilot
Set-Location .\RunningHub-Copilot
git status
git tag --list
git switch -c windows-dev
```

2. 在 Chrome 打开 `chrome://extensions`，开启开发者模式，点「加载已解压的扩展程序」。选择刚克隆的 `RunningHub-Copilot\Chrome扩展` 文件夹。修改源码后在扩展管理页点重新加载，再开侧栏。确认版本为 0.26.0。
3. 在 Windows Chrome 里单独登录 RunningHub，打开两个工作流，勾选后点「只读检查」。先核对报告，勿直接用生产工作流做写入、上传、扣费测试。
4. 如需 AI，请用新建的 DeepSeek 密钥在扩展内连接。浏览器会话、账号、密钥、私有工作流和本机经验不随 Git 传输。
5. 首次提交前按需要用 `git config user.name` 和 `git config user.email` 设置本仓库的作者信息。检查 `git status` 与 `git diff` 后再提交。示例只暂存插件源码。

```powershell
git add -- Chrome扩展
git diff --cached
git commit -m "Update Windows Chrome integration"
git bundle create ..\RunningHub-Windows.bundle --all
```

bundle 是离线快照，不能向文件执行 `git push`。在 Mac 的原仓库里可用以下命令查看 Windows 回传分支，确认后合并。若你在 Windows 上另选了分支名，需要相应修改命令。两边并行工作时不要覆盖对方目录。

```sh
git bundle verify "$HOME/Downloads/RunningHub-Windows.bundle"
git fetch "$HOME/Downloads/RunningHub-Windows.bundle" refs/heads/windows-dev:refs/remotes/transfer/windows-dev
git diff main...transfer/windows-dev
git merge transfer/windows-dev
```

从 bundle 克隆时 Git 自动把原文件路径记录为 origin。如要保留离线来源并连接在线仓库，可用 `git remote add github https://github.com/zhujx0882/work-comfyui.git` 和 `git fetch github --tags`，再核对分支后合并。

## 测试和打包

建议 Node.js 24。在仓库根目录执行 `node verify.mjs` 即可完成基础测试，不需要安装依赖。完整测试在隔离浏览器内运行，使用模拟站点与模拟模型响应。首次运行需要下载依赖和 Chromium。LiteGraph 0.17.2 是固定的兼容性测试依赖，npm 已标记停止维护，运行插件时不加载此包。

```powershell
npm.cmd ci --ignore-scripts
npx.cmd playwright install chromium
npm.cmd run test:all
```

使用 Python 3 打包可执行 `py -3 package.py dist`，macOS 对应 `python3 package.py dist`。先同步更新 manifest、package.json、package-lock.json 和说明中的版本号。打包工具不会覆盖已有的同名文件。新增运行时脚本或资源时记得更新 package.py 白名单。无需打包即可在 Chrome 加载开发目录。

仅测试创作与剪辑可运行 `npm.cmd run test:studio`，使用隔离的 Chromium 和本机合成片段。手册入口回归运行 `node manual-test.cjs`。要生成同版 PDF 和弹窗预览，先创建一个空目录，将环境变量 `MANUAL_OUT` 设为其路径后运行该测试。测试使用隔离的 Chromium，不访问在线工作流。发布前核对手册页眉、打印页眉及清单版本。

## 仓库导览

| 文件 | 用途 |
| --- | --- |
| Chrome扩展/studio.html、studio.css、studio.js | 首页、创作确认、作品与分镜 |
| Chrome扩展/director.js、engine.js | 生成草稿、选页与按次执行 |
| Chrome扩展/bridge.js、recovery.js | 编辑器通信、任务锁和只读跟踪 |
| Chrome扩展/library.js、film.js | 本机项目与图片、视频取样与合成 |
| Chrome扩展/manifest.json、worker.js | 访问域名、权限、侧栏入口 |
| Chrome扩展/manual.html、manual.css、manual.js | 紧凑手册、独立手册、离线阅读和打印样式 |
| Chrome扩展/panel.html、panel.css、panel.js | 多页选择、预览、自驾、经验库、撤销和任务回执 |
| Chrome扩展/canvas.js | 网页内执行的独立函数，读取和校验目标画布、处理写入和执行事件 |
| Chrome扩展/attachments.js | 本地校验附件、转码图片及准备参考内容 |
| Chrome扩展/plan.js | 本地指令与 DeepSeek 规划、字段和范围校验 |
| Chrome扩展/file.js、structure.js、media.js | 文件适配、结构操作和素材引用 |
| verify.mjs、verify-exports.mjs | 基础测试与普通 JSON / API JSON 参数比对 |
| structure-test.mjs | 无依赖，验证按名称连线、批量删除、重路由与子图保护 |
| chrome-test.cjs、litegraph-test.cjs | MV3 集成测试和 LiteGraph 图形库测试 |
| frontend-test.cjs | 使用 ComfyUI 前端发行包、模拟 HTTP 与 WebSocket 服务的集成测试 |

可选的完整前端测试需要 Python 3 和 ComfyUI 前端 1.36.14 的原始 wheel。测试会校验文件摘要并临时解压，不需要安装 ComfyUI 或 GPU。

```powershell
py -3 -m pip download --no-deps --only-binary=:all: --dest dist comfyui-frontend-package==1.36.14
node frontend-test.cjs .\dist\comfyui_frontend_package-1.36.14-py3-none-any.whl
```

[使用说明](使用说明.md) 和 [验证记录](验证记录.md) 含操作示例、已验证范围与待测项目。v0.1.0、v0.2.0、v0.6.0 标签由已存的 ZIP 导入，版本内容可追溯，历史提交时间为导入时间。旧版 v0.1.0、v0.2.0 的自测脚本位于 Chrome扩展 目录。v0.7.0 起测试和脚本统一放在项目根目录。

## 单图实测范围

v0.9.4 已在 Mac Chrome 用本地指令完成一次单图生成，并通过原图核验。网页曾在受理后报错，历史记录也可能延迟出现。出现无编号、空列表或响应失败时，请先查看平台历史任务并核对原图，避免重复扣费。详见[验证记录](验证记录.md)。

## 核对实测成图

使用 Node.js 22.18 或更高版本。下载平台原图和同一次提交的普通工作流 JSON。保留 PNG 中未压缩的 prompt 元数据以及工作流中的具名参数。运行以下命令进行本机比对，不上传文件，不调用模型。

```sh
node verify-render.mjs result.png workflow.json
```

工具核对原图尺寸、执行节点、端口连线和具名输入，并调用插件的单图识别逻辑确认正向节点。仅验证标准 7 或 11 节点单图。文件元数据可被改写，校验结果不证明图片来源、任务编号或计费情况。

## 离线检查上一段尾帧

安装 Python 依赖 av、numpy 后运行以下命令。只读取可信本机视频。

    python -B video-test.py
    python -B verify-video.py clip.mp4 --width 1280 --height 736 --fps 24 --seconds 10.125 --cut 10

--seconds 指原片的期望时长，--cut 是分段计划的剪切时间。上例检查 9.99 秒对应的画面，与插件提取上一段尾帧的时点一致。relay.frame_number 从 1 开始。省略 --cut 时沿用整片核验格式。

交接点超出片长会报错。灰度样本中至少 98% 接近黑色、连续约 0.75 秒未检测到明显变化或交接点与上一帧时间相差超过两个帧周期时，工具会提示复核并以状态 1 退出。主动淡出和定帧也可能触发提示。场景与人物是否符合脚本仍需目视确认。

连续拍摄时，若已取得下一段原片，可检查片段之间是否有突变。

    python -B verify-video.py clip.mp4 --width 1280 --height 736 --fps 24 --seconds 10.125 --cut 10 --next next.mp4

工具取交接帧与下一段的首帧，对齐为 96×96 的 RGB 样本。尺寸不同会提示复核并跳过比较。每个样本点的差值为三个通道绝对差的平均值，取值 0 至 255。全图均值超过 30，或至少 20% 的样本点差值超过 64 时，transition.warnings 会提示检查，退出状态为 1。以上为经验阈值。主动转场、镜头运动或色调变化也可能触发提示。下一段的完整时长与画面质量需单独检查，任务归属和原图一致性仍须独立核对。

### 定位片段中途的黑场和停顿

    python -B verify-video.py clip.mp4 --width 1280 --height 736 --fps 24 --seconds 10.125 --cut 10 --scan

加上 `--scan` 后，按显示时间戳检查从片头到剪切点的内容，忽略剪掉的余量。省略 `--cut` 时检查整段。可同时用 `--next` 单独核对下一段首帧。报告的 `scan` 部分列出每类最长异常区间，`start` 和 `end` 是相对首帧的秒数，方便定位回放。

- `black` 表示至少 98% 的灰度样本不超过 12，持续至少 0.25 秒。
- `still` 表示相邻灰度样本平均绝对差不超过 0.25，画面持续至少 0.75 秒。
- `gap` 表示时间戳间隔超过两个平均帧周期，缺帧区间单独报告。

触发以上提示时退出状态为 1。主动停顿、暗场和变帧率也可能触发提示，压缩噪声可能掩盖静止。请结合脚本回看，避免据此自动重做。
