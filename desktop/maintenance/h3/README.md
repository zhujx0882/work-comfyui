# H3 加速部署与验收

适用本次检查的优云 RTX 4090、烟火 AI 和原生 MiniMax H3。项目选择「原工作流」即可回退。新模型和节点与原目录中的其他文件独立，不替换原有 BF16 底模。云端队列未空或尚有原回执待回收时，保留原服务。

## 安装材料

1. Sage 路径使用云端现有 [KJNodes](https://github.com/kijai/ComfyUI-KJNodes) 的 `PathchSageAttentionKJ`，按模型启用，配置为 auto。Sol 使用已有的 `SolAttnPatch`，仅对符合条件的独立环境镜头启用。无需修改 ComfyUI 启动参数。
2. 用 `prepare_vsa.py <上游仓库> <输出目录>/ZhijiaH3VSA` 从 [Ref2VA VSA 固定提交](https://github.com/Kablex/ComfyUI-Ref2VA-VSA/tree/323a0a5f7c636cc70f95464145732f81f04a72e9) 构建。保留许可证，单独注册 `ZhijiaH3RefVSAPatch`。每条模型链独立持有 50 层门控，不向共享模型写入属性。调用原生 H3 的 original_block，只有注意力计算使用新实现。需要原生 H3 的 attention 参数和 comfy-kitchen CUDA 后端。
3. 只将安装材料目录中的 `ZhijiaH3VSA` 放进云端 `/root/ComfyUI/custom_nodes`，确保运行中的服务安全结束后再加载。不要用全局强制清理进程的启动脚本热切换。节点未加载时智驾会显示提示，并按已识别的路径运行。
4. 在云端使用 `fetch_models.py` 下载 [Ref2VA INT8](https://huggingface.co/Comfy-Org/MiniMax-H3)、[门控矩阵](https://huggingface.co/barelymining/ComfyUI-MiniMax-H3-FastVideo)和 [4 步 LoRA](https://huggingface.co/lightx2v/Minimax-h3-Turbo)。清单固定文件长度、源版本和 SHA-256。完整校验前文件名以 .part 结尾。每段下载有范围校验和完成标记。三份权重共约 26.78 GB，另需保证下载后至少保留 15 GiB 的空闲空间。仅使用直连，支持中断续传。
5. 下载与检查使用 `/root/.zhijia-h3-431` 中的 range.lock 和 verify.lock。进程退出即释放排他锁，单独遗留的文件不阻碍关机。只对智驾已接管的开机批次自动计时，不覆盖平台定时关机。

## 不提交视频的验证

- 本地运行 `python3 -B maintenance/h3/test_fetch_models.py` 验证断点续传、哈希失败及原文件保护。另有存储与空闲测试 `python3 -B test_cloud_storage.py`。
- Swift 测试的 `--h3-check` 模式从标准输入读取按节点名合并的 object_info，覆盖 0、1、3、9 张输入，生成 `dist/h3-431/check-graphs.json`。本机测试模拟补齐 VSA 清单，云端校验用实际清单。仅使用内置测试文字和图片文件名。
- 云端三个检查脚本置于 `/root/.zhijia-h3-431`，在 `/root/ComfyUI` 目录使用实例的 py312 解释器依次运行。先确保服务队列空闲。check_graphs.py 用 ComfyUI 自带示例文件和临时输入目录检查工作流。check_attention.py 在 GPU 上检查三种算子、短序列回退和保护层。check_weights.py 核对模型、LoRA、门控矩阵和原生参考图布局，并检查单层前向运算。均不提交 /prompt，不上传用户素材。
- 上线成片对照需统一种子、画幅、帧数、参考图、提示词和档位，分别记录冷启动、热运行、质检和重做。先核对人物、服装、道具、动作和接续，再比较通过质检的每秒成片耗时。未经这一步，不能把算子结果当作整镜提速。

## 4090 算子测试

使用原生 H3 注意力、8 个头、单头维度 128、BF16、位置编码与合成输入。每项预热后取 7 次中位数，单位毫秒。VSA 使用合成门控。Sol 在 12,288 个词元以下回落到 Sage，并保留首尾各 3 层。

|测试序列长度|原生|Sage|Sage + Sol|VSA 合成门控|
|---:|---:|---:|---:|---:|
|4,608|1.245|0.860|0.866（回落）|2.047|
|15,872|8.099|3.604|3.317|4.497|
|28,112|23.510|9.144|7.247|10.212|

Sage 与原生结果的余弦相似度在以上合成输入中为 0.99958–0.99985。两组长序列 Sol 为 0.80649 和 0.83264，VSA 使用合成门控为 0.90692 和 0.93383。此数值不代表视频质量。默认只启用 Sage。当前电影档不会触发两种稀疏路径。

## 4.31.0 验收记录

- 桌面安装路径与签名检查通过。综合模拟回归输出 139 条 PASS，存储、语音、下载器共 16 项 Python 测试通过。另用两份已有工程进行只读绑定与提示词检查。
- 优云三个权重均通过 SHA-256。实机识别 50 层 MiniMaxH3Model，激活精度 BF16，4 步 LoRA 匹配到 208 个参数，独立门控矩阵的形状为 7168 × 5376。真实权重单层输出 704 × 5376，全部为有限值。原始、Sage、Sage 加 Sol、VSA 分支的选项隔离检查通过。
- 云端隔离进程对 0、1、3、9 张输入调用 ComfyUI 的 validate_prompt，四组通过。原生 PackedLayout 对 1、3、9 张输入的保护区及清理测试通过。9 张图片只验证布局能力，实际生成会回落至 Sage。
- 正在使用的 ComfyUI 主进程保留现有历史，新增 VSA 节点下次启动后加载。直到节点与权重全部可见前，多参考试验回退。验证期间未提交视频任务，尚无同种子真实成片、人物一致性和端到端费用对照。
