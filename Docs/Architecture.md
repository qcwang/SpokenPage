# 声落纸 Mac 首版架构

这里记录当前本机试用版的实现与验证边界。功能编号对应 [产品方案](Product.md)。宿主是原生 SwiftUI 应用，每次推理启动一个本地 MLX 子进程。录音、文稿和模型都留在 Mac 上，应用不启动 HTTP 服务，不依赖 Ollama。

## 模块与数据流

| 位置 | 责任 | 对应需求 |
|---|---|---|
| [AppStore.swift](../Sources/AppStore.swift) | 主线程管理选中项目、编辑、录音与回放、确认框、任务生命周期 | R01、R02、R04–R09 |
| [Library.swift](../Sources/Library.swift) | 项目记录、三稿、来源修订号、原音副本、持久化、搜索和波形计算 | R03、R05–R09 |
| [Engine.swift](../Sources/Engine.swift) | 检查文件、音频转码、启动或取消推理、解析进度与结果 | R01、R04、R06 |
| [worker.py](../Engine/worker.py) | 分段识别、精修、结构化抽取与合并纪要 | R04、R06 |
| [briefing.py](../Engine/briefing.py) 和 [UIQuestions.swift](../Sources/UIQuestions.swift) | 当前简报检索、证据校验、聊天记录 | R11 |

### 设置与模型下载

[模型设置](../Sources/UISettings.swift)按用途记录路径和一个下载位置。默认没有选中的模型。[安装脚本](../Engine/model_install.py)只处理用户点选的路径和模型类型。下载进程按[版本清单](../Engine/model_files.json)读取公开文件，将数据流写入所选位置下的临时文件夹。文件长度和 SHA-256 校验成功后提交新目录。选择已有模型时直接校验，成功后更新 UserDefaults。断开关联不会删除文件。说话人模型单独配置，普通转写传入 `speakers=1`。

### 简报问答

提交时先保存问题和简报版本，再将当前简报正文和问题交给本机进程。固定栏目问题直接摘取对应条目。其他问题按批查找原文，逐项核对编号、引文与角色后，再让本地模型独立判断所选原文是否能回答问题。程序只拼接简报原文，宿主再次检查每行来源。长段落切分、同名角色和模糊问题可能导致漏检或错选。

问答随项目写入可选字段 `questions`，用项目 ID 和提问 ID 匹配异步结果。简报正文变动时更新 `briefVersion`，与原稿修订号相互独立。未完成的提问保留为空答案，重开后可重试。

### 一次录音如何进入编辑器

1. 用户点击录音才请求麦克风权限。[AVAudioRecorder](https://developer.apple.com/documentation/avfaudio/avaudiorecorder) 将单声道、24 kHz、16 位 PCM 写入项目的 `recording.caf`。导入时复制一份 M4A、WAV 或 MP3，检查能否解码。回放和波形读取项目内原音。
2. 先保存项目，再用系统 `afconvert` 将原音转换到本次任务独占的临时目录，生成单声道 16 kHz PCM16 WAV。按每小时估算，录音原件约 173 MB，转写临时文件另占约 115 MB。任务退出时宿主清理临时目录。强制结束宿主可能遗留临时文件。
3. 说话人模块先读取整段音频。ASR 阶段每次读取最多 45 秒，非末段在最后 10 秒内查找低能量的 100 毫秒窗口，从中点切分。各段按时长设置输出预算。达到上限或检测到长串循环时，丢弃该次异常输出，在原始片段中点附近找低能量的 50 毫秒窗口，仅对该段递归拆分，最多 6 层。每次按原始采样位置切分，补零不计入时长，子段继承原说话人。切分仍可能影响跨边界的词。小于 3 秒或达到最大深度后，调整重复惩罚再试一次。仍失败时保留其他段落，插入待核对时间范围并提示回听。全部失败或没有有效文字时不替换旧稿。本次任务内复用已成功的结果，取消、退出或中断进程后重新开始。
4. 用户校对逐字稿后手动选择精修或纪要。整理进程读取提交时的文本快照，优先沿句界分段，精修每段输入预算 2,400 个 token，纪要每段 1,800 个 token，单次输出上限 4,096 个 token。聊天模板禁用思考输出。精修按原顺序拼接，纪要按章节合并并去除完全相同的条目。每项待办须附可在逐字稿定位的原话作为内部证据。程序筛掉无原文依据或明显未决的任务，负责人和期限仅在同一引文中可找到时才显示，缺失写「未提及」。这是基于原文及中文措辞的规则，改写、漏引或跨句可能导致漏项。生成纪要时，收到完整 JSON 对象后立即停止该段生成。若模型循环重复、达到上限时结果仍不完整或字段结构错误，则只重试失败段。每次将该段输入预算减半，保留说话人标签，最多拆分两层。极短段直接用精简提示词重试一次。各段全部通过校验后才提交。若重试仍失败，应用提示出错段号并保留原稿。跨段纠正、同名人和意图仍需人工核对。
5. 模型进程只返回结果，宿主负责保存。转写进程先执行[说话人分组](Speakers.md)，再按发言回合加载并复用 ASR。进程退出释放资源。当前没有精确对齐或重叠人声分离，不展示推测的句子时间戳。[Qwen3-ASR 官方说明](https://github.com/QwenLM/Qwen3-ASR) 中的强制对齐需要额外模型。

### 一致性与恢复

- 录音、导入与推理共用一个任务位，不排队。任务实例及项目 UUID 共同约束回调。切换历史记录并不改变当前任务的写入目标，已取消任务的迟到结果不能覆盖编辑。
- 资料库位于 `~/Library/Application Support/SpokenPage/Projects/<UUID>/`。每条记录保存一份原音和一份原子更新的 `project.json`。每种文稿保存当前版本，重新转写额外保留一份 previousTranscript 供恢复，已有稿件重新生成需确认，只有成功才替换。逐字稿修订号变化时旧整理稿仍可读且标为来源过期。
- 修改后延迟约 400 毫秒保存，切换和导出前立即提交。重启时尝试恢复只有录音文件的中断项目。推理中途退出后可从已入库原音重试，无分段断点续跑。删除移入系统废纸篓，外部导入源与已导出文档保持不变。
- 文稿和音频采用普通本地文件保存，未额外做应用层加密。复制操作使用系统剪贴板，导出的文件受用户选择的目标位置及其同步设置影响。

## 进程接口

宿主使用 `Process` 调用项目的 `.venv/bin/python3 -I -B -u` 和随应用复制的推理脚本。标准输入只接受一行 UTF-8 JSON，接着关闭写端。每个进程只执行一次请求。以下路径用于说明结构，运行时由宿主传绝对路径。

```json
{"action":"transcribe","audio":"/绝对路径/input.wav","text":"","modelPath":"/指定位置/转写模型","speakerPath":"/指定位置/Speakers"}
{"action":"polish","text":"请把周会安排在下周一。","modelPath":"/指定位置/整理模型"}
{"action":"minutes","text":"小王下周一交提纲。","modelPath":"/指定位置/整理模型"}
```

标准输出每行一个 JSON 对象。零到多条 `{"status":"正在加载转写模型"}` 后，成功以 `{"text":"正文"}` 和退出码 0 结束。失败以 `{"error":"中文原因"}` 和非零退出码结束。取消由宿主终止子进程。音频路径与正文不会写入命令行参数。进程在引入 MLX 之前启用 [Hugging Face 离线配置](https://huggingface.co/docs/huggingface_hub/en/package_reference/environment_variables) 并关闭其遥测，使用指定本地路径，不自动下载缺失权重。

## 复建和验证

0.2 增加 sherpa-onnx 2.0.4、两份本地 ONNX 权重和说话人测试，详见[多人版实现与验证](Speakers.md)。以下性能数据来自 0.1。

本次实测环境为 Apple Silicon、macOS 27.0.1、CPython 3.13.1、MLX 0.33.0、mlx-audio 0.6.13、mlx-lm 0.32.2。Swift 宿主的部署目标不等于所有 Python 依赖的最低支持版本。本机使用已有的两个模型目录。

| 目录 | 权重字节数 | 已核验内容 |
|---|---:|---|
| [Qwen3-ASR-1.7B-8bit](https://huggingface.co/mlx-community/Qwen3-ASR-1.7B-8bit) | 2,463,307,541 | 1,101 个张量，使用 vocab.json 和 merges.txt |
| [Qwen3-4B-MLX-4bit](https://huggingface.co/Qwen/Qwen3-4B-MLX-4bit) | 2,137,326,367 | 904 个张量，使用 tokenizer.json |

两套权重的张量键与各自索引吻合，最后偏移与文件长度一致。应用使用用户在设置中指定的完整目录。开发测试使用 `~/Models/` 中保留原目录名与配套配置的两套模型。安装脚本只安装 [锁定依赖](../Engine/requirements.lock)，不改动模型。首次安装依赖需联网。以下命令从项目根目录执行。

```sh
Engine/bootstrap.sh
.venv/bin/python3 -B Engine/test_worker.py
.venv/bin/python3 Engine/smoke.py
./build.sh
```

- 离线测试覆盖分段音频无丢帧、静音、长文预算、纪要字段、待办依据、重复生成、局部重试、说话人标签与错误协议。无需 GPU 或真实模型即可运行。
- [合成语音联测](../Engine/smoke.py) 需要能使用系统中文语音 Tingting 和 Metal 的桌面会话。脚本合成 16.015 秒的中文会议语音，依次验证转写、精修、会议纪要，再对校订稿做一次纪要回归，检查未决问题不会变成待办。首次单独加载并转写用时 5.74 秒。下面为随后一次完整联测，可能受系统缓存影响。峰值来自 `/usr/bin/time -l` 的 peak memory footprint，仅统计各推理进程。这次启用了离线参数，未断开整机网络或抓包。

| 操作 | 进程耗时 | 峰值占用 |
|---|---:|---:|
| 转写 | 2.11 秒 | 4.07 GB |
| 精修稿 | 1.59 秒 | 3.03 GB |
| 会议纪要 | 1.85 秒 | 3.12 GB |

测试中，纪要保留了改口后的十五分钟、小陈周五前交提纲、未分配的听众反馈和待定的音乐。合成文本「第一期」被识别为「第幺七」，精修后变成「第十七期」。建议回听并校对人名、数字和专名后再整理。另以两段相同测试音频中间插入 75 秒静音，107 秒的转写跨越切分点，首尾均保留。该样例不能代表连续长会议的准确度或性能。

## 独立发行前

当前 `.app` 引用项目内的虚拟环境及本机模型，移动项目后要重建。开发构建使用临时签名。独立分发需在干净机器验证不依赖开发路径，落实运行时打包、权重与依赖许可、[签名及公证](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。启用应用沙盒时以用户选择目录和[安全范围书签](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox)授权模型读取。

后续可沿现有任务契约验证 [MLXAudioSTT](https://github.com/Neywa-Labs/mlx-audio-swift) 与 [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm)。需确认 ASR 8bit 权重兼容性和连续长录音表现，再决定是否替换子进程。纯 Swift 的 GPU 路线还需要 [Xcode 构建 Metal 着色器](https://github.com/ml-explore/mlx-swift#swiftpm)，本机当前仅有 Command Line Tools。
