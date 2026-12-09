# LocalLLM — 本地大模型部署（KVMem + Qwen4-35B-A3B）

用 KVMem（PolyStrata 内存分层引擎）在 8 GB 显存 / 16 GB 内存的笔记本上运行
Qwen4-35B-A3B（MoE），支持远超显存容量的上下文预算。整目录可直接删除完成卸载。

## 快速开始

| 操作 | 命令 |
|---|---|
| 启动模型 | 双击 `start-kvmem.cmd`（等 20–40 秒出现 Ready） |
| 停止 | 双击 `stop-kvmem.cmd` |
| 查看状态 | 双击 `status-kvmem.cmd` |
| 网页控制台 | 双击 `start-kvmem-ui.cmd` → http://127.0.0.1:18199/monitor/ |

- API 服务：`http://127.0.0.1:18200`（OpenAI `/v1/chat/completions`、Anthropic `/v1/messages`）
- 网页控制台：调参、启停、监控显存/内存/日志。模型是控制台的子进程，控制台关闭模型即停。
- 控制台「配置」页（`/monitor/#config`）可直接填参数启动，效果与脚本相同。

## 目录结构

```
D:\\LocalLLM
├─ start-kvmem.cmd / stop-kvmem.cmd / status-kvmem.cmd   启停与状态
├─ start-kvmem-ui.cmd                                    网页控制台（端口 18199）
├─ scripts\          启动/停止/状态/控制台逻辑（参数入口 kvmem-start.ps1）
├─ kvmem\            引擎本体（runtime / workers / backends / ui / tools）
├─ models\Qwen4-35B-A3B\   主权重 00001（15.5 GB）+ 分卷 00002（11.5 GB）
├─ downloads\        视觉头 mmproj BF16（0.9 GB，可选）
└─ logs\             运行日志、kvmem.port、kvmem.apikey（密钥，勿上传）
```

## 常用启动参数

默认：`-Budget 98304 -Reserve 8192 -Context 262144 -HostMiB 6144 -KvType q8_0 -Sessions 1 -Effort medium -Port 18200`

| 参数 | 含义 |
|---|---|
| `-Budget` | 上下文预算（实际可用对话长度），KV 分层存放 |
| `-Reserve` | 留给本轮输出的余量 |
| `-HostMiB` | 引擎可用内存上限（16 GB 机器建议 ≤6144，内存不足降到 4096） |
| `-Effort` | 思考强度：none / low / medium / high / max |
| `-Bind lan` | 监听 0.0.0.0 供局域网访问（必须带 API key） |
| `-Vision` | 开启读图，自动在 `downloads\` 找 mmproj；`-VisionDevice cpu|gpu` |
| `-Port` | 服务端口，默认 18200 |

```powershell
# 局域网开放
powershell -File scripts\kvmem-start.ps1 -Bind lan
# 省内存
powershell -File scripts\kvmem-start.ps1 -Budget 32768 -HostMiB 4096
# 读图（CPU 编码，不占显存）
powershell -File scripts\kvmem-start.ps1 -Vision
```

## 客户端接入

API key 在 `logs\kvmem.apikey`（首次生成后固定复用；`-Bind lan` 时所有请求必须携带）。

**OpenAI 兼容**

```bash
K=$(cat D:/LocalLLM/logs/kvmem.apikey)
curl http://127.0.0.1:18200/v1/chat/completions \
  -H "Authorization: Bearer $K" -H "Content-Type: application/json" \
  -d '{"model":"kvmem-polystrata-qwen4","messages":[{"role":"user","content":"你好"}],"max_tokens":256}'
```

**Anthropic 兼容**（如 Claude Code，`~/.claude/settings.json`）

```json
{
  "env": {
    "ANTHROPIC_BASE_URL": "http://127.0.0.1:18200",
    "ANTHROPIC_AUTH_TOKEN": "<logs\\kvmem.apikey 的内容>",
    "ANTHROPIC_MODEL": "kvmem-polystrata-qwen4",
    "ANTHROPIC_SMALL_FAST_MODEL": "kvmem-polystrata-qwen4"
  }
}
```

## 获取引擎与模型

**引擎整合包（A/N 卡）**：https://github.com/kvmem/kvmem/releases/tag/v0.20.poly1（Windows x64 NVIDIA 版）

**模型下载**

- 低配省内存（GSQ-RCO 混合精度）：https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF （Apache-2.0）
- 主流 Q4 档：https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF

**量化怎么选**：00002 分卷走固态不占显存，主要看 00001 大小。
流畅条件 ≈ 显存（6G 起）+ 内存 ≥ 00001 大小 + 4~6G 余量：

| 配置 | 推荐量化 | 00001 大小 |
|---|---|---|
| 6/8/12G 显存 + 16G 内存 | GSQ-RCO IQ3_XXS / IQ3_S | 15.5G / 16.6G |
| 16+16G、8/12+24G（主力） | Unsloth UD-Q4_K_M / UD-Q4_K_XL | 23.7G / 24.7G |
| 38G+ 内存 | 稳跑 Q4，或 UD-Q5_K_XL / UD-Q6_K_XL | 27.8G / 30.5G |

**00002 分卷配置**（通用，11.5G 够用）：

- Unsloth 量化：直接取对应的 00002 分卷，与 00001 放同一英文目录。
- GSQ-RCO：不自带 00002，任取一份分卷放同目录，文件名把 `00001` 改成 `00002` 即可（可复用）。
- 硬盘充裕可在 GSQ 的 ngram 目录选 8 位（21.8G）或 16 位（41G）ngram 分卷。
- 启动时只选 00001。

**视觉头（可选，看图用）**：Unsloth 仓库下载 `mmproj-F16.gguf` 或 `mmproj-BF16.gguf` 放同目录；
控制台「模板与图像」勾「启用图像输入」，编码器留空。N 卡显存紧用 GPU Overlay（按需加载卸载），
A 卡或 6G 显存用 CPU，大显存高频看图可 GPU 常驻。

**本目录实际使用的版本**（校验值见 `kvmem\SHA256SUMS`）：

| 文件 | 大小 | 来源 |
|---|---|---|
| `...-00001-of-00002.gguf` 主权重 | 15.5 GB | ISTA-DASLab GSQ-RCO IQ3_XXS |
| `...-00002-of-00002.gguf` 分卷 | 11.5 GB | unsloth UD-Q4_K_M 的 00002 |

校验：`Get-FileHash models\Qwen4-35B-A3B\*.gguf -Algorithm SHA256`

> 注意：模型放 NVMe 固态；上表未计系统后台开销，可酌情浮动。
> 日常用「极速档 16K+2K」，Agent 场景切「质量档 32K+4K」。


## 常见问题

| 现象 | 处理 |
|---|---|
| 启动超时 / 未就绪 | 看 `logs\kvmem-server.log` 尾部；多为内存不足 |
| 系统卡顿 | 降 `-HostMiB`（4096）或 `-Budget` |
| 端口被占用 | `-Port 18201`，或先 `stop-kvmem.cmd` |
| 残留进程 | `taskkill /IM strata-poly.exe /F` |
| 首 token 慢 | 正常预填充耗时（约 1K token/s），命中前缀缓存后很快 |
| 只有思考没有正文 | `-Effort none` 或 `max_tokens` ≥512 |

## 卸载

先 `stop-kvmem.cmd`，然后直接删除整个 `D:\LocalLLM` 目录（无注册表、无服务、无开机自启）。
