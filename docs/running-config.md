# 当前运行配置（实测快照）

> 记录时间：2026-12-09 ｜ 记录方式：`Get-CimInstance Win32_Process` 读取 18200 端口进程真实命令行 + `/v1/models`、`/props` 接口
> 用途：复现同一套参数。机器：RTX 4070 Laptop 8 GB / 16 GB RAM / NVMe。

## 引擎启动参数

```
模型      : models\Qwen4-35B-A3B\Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf
后端      : PolyStrata (kvmem\workers\polystrata\strata-poly.exe)
GPU       : NVIDIA RTX 4070 Laptop (GPU-f84021bd-434c-0a30-4f4d-96060d047dc3)
监听      : 0.0.0.0:18200
context   : 262144
budget    : 98304          # 96K 上下文预算
reserve   : 8192
host-mib  : 4096           # 内存上限 4 GB
prefill   : 512
max-tokens: 1024
kv-type   : q8_0
vram-reserve-mib   : 256
retained-sessions  : 1
thinking-mode      : on
reasoning-effort   : medium
```

完整命令行：

```
python.exe kvmem\tools\polystrata\server.py ^
  --source kvmem\backends\polystrata ^
  --worker kvmem\workers\polystrata\strata-poly.exe ^
  --model models\Qwen4-35B-A3B\Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf ^
  --gpu GPU-f84021bd-434c-0a30-4f4d-96060d047dc3 ^
  --host 0.0.0.0 --port 18200 ^
  --context 262144 --budget 98304 --reserve 8192 ^
  --host-mib 4096 --prefill 512 --max-tokens 1024 ^
  --kv-type q8_0 --vram-reserve-mib 256 --retained-sessions 1 ^
  --thinking-mode on --reasoning-effort medium
```

## 接口侧生效值

| 项 | 值 |
|---|---|
| 模型名 | `kvmem-polystrata-qwen4`（status: loaded） |
| 名义上下文 `n_ctx` | 262144 |
| 默认采样 | temperature 1.0 / top_p 0.95 / top_k 20 |
| 默认输出上限 | 1024 tokens |
| 思考强度 | 引擎参数 medium；`/props` 服务默认 high（请求级可覆盖） |
| preserve_thinking | true |

## 资源占用（运行时采样）

| 项 | 值 |
|---|---|
| 显存 | 7587 MiB / 8188 MiB（约 93%） |
| 内存 | 6.8 GB / 15.8 GB 已用（剩 9.0 GB） |
| 内存载荷预算 | 4096 MiB |

余量偏紧（显存 93%），若出现 OOM 或系统卡顿，优先降 `budget`（如 65536）或 `vram-reserve-mib`。

## 复现方式

**脚本**（`start-kvmem.cmd` 已是局域网模式）：

```powershell
powershell -File scripts\kvmem-start.ps1 -Bind lan -Budget 98304 -HostMiB 4096 -Sessions 1
```

**页面**：`start-kvmem-ui.cmd` → 「配置」页按上表填写 → 「启动」。
注意页面配置保存在浏览器 localStorage，需点「用当前设置更新」存入「我的模板」后才会长期保留。
