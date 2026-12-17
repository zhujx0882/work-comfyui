# RunningHub 智驾 Chrome 扩展 0.1.0
这是 Mac 工作区现有源文件快照，未核对浏览器已加载版本。解压后直接选择含 manifest.json 的根目录。插件脚本保持原样。verify.mjs 仅更新导入路径，可用 Node 22.18+ 执行 node verify.mjs。

## 交接情况
panel.js 管理多页选择、预览、分页面应用与撤销。canvas.js 读取 ComfyUI / LiteGraph，plan.js 处理本地命令与 DeepSeek，file.js 处理 JSON。此前通过模拟页面测试，真实 RunningHub 画布尚未验证。压缩包不含密钥、登录信息或真实工作流文件。

公开详情页（非已登录编辑器链接）
- Flux 文生图 https://www.runninghub.cn/post/1819583592967110658
- Flux 图生图 https://www.runninghub.cn/post/1819700411573145602

本轮授权范围是读取及预览。不要修改、保存、运行真实工作流或消耗算力。无法读取编辑器时请说明具体阻碍，不将模拟数据作为实测结果。
