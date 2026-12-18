---
name: simulink-example-models
description: Use ONLY when working in the Simulink_Wiki model repository (E:\00_ModelWorkspace\2021b\Gitea\Simulink_Wiki): building or editing Simulink/Stateflow/Simscape example models, adding new example topics/folders, exporting interactive web views via GenerateWebview, tagging release versions (V0.0.x), or verifying WebView/CSV outputs. Covers model conventions, lib/ library rules, sldd parameter export, layout requirements, and the tag→export→CSV release pipeline.
---

# Simulink_Wiki 示例模型库维护

本项目是 Simulink 建模示例模型库（MATLAB **R2021b**）：按主题搭建教学示例模型，
导出交互式 Web View 供学习交流建模知识。本 skill 指导示例模型搭建与版本发布全流程。

## 仓库结构与约定

| 位置 | 内容 |
|---|---|
| `simulink_blocks/` | 基础模块示例（`blocks_example.slx`、`Array2U16.slx`、`params.m`）；`lib/DelayOnOff.slx` 为自定义库 |
| `stateflow/` | Stateflow 示例（状态机/事件/图形函数/Simulink Function 等） |
| `function_call/` | 函数调用触发示例 |
| `mask_test/` | Mask 示例：`MaskTest.slx` + 同目录 `MaskTest.sldd` |
| `simscape/` | Simscape 物理建模示例 |
| `GenerateWebview.m` | 导出主脚本（MATLAB，仓库根运行） |
| `gen_model_path_csv.py` | 路径 CSV + 导航页生成（由前者自动调用，也可单独跑） |
| `WebView/`（gitignored） | 导出产物：`{tag}/{model}/`、`webview_links/{tag}.csv`、`cache/*.json`、`index.html` |

### 硬性约定

1. **一个主题一个文件夹，一个主示例 `.slx`**：文件名 = 模型名，主题内唯一。
2. **模型自包含**：所需自定义库块放该主题 `lib/` 子目录（`lib/` 下 `.slx`
   不导出 webview，导出时只临时 addpath 用于链接解析）。
3. **`.sldd` 必须与 `.slx` 同目录**才会被导出为 `{model}_parameters.csv`
   （列：Variable Name,Data Type,Value,Comment）。
4. **布局必须整洁**：webview 面向学习者，保存前用
   `Simulink.BlockDiagram.arrangeSystem(sysPath)`（或手工）整理布局，
   信号线不交叉、块对齐、命名有语义。
5. `WebView/`、`*.mat`、`slprj/`、`*.slxc` 等已被 `.gitignore` 排除，不入库。
6. **自动生成模型后禁止自动 `git commit`**：`arrangeSystem` 自动布局仅作保底，
   用户随后会**手动调整布局**使其更美观。搭完模型 → 保存 → 自检通过后即停，
   **告知用户等待其调整布局**；用户确认后才执行 commit（commit 由用户明确
   触发，或用户说"可以提交了"再提交）。

## 新增示例模型流程

1. **确认需求**（用 `question`）：主题名/文件夹名、示例要演示的知识点、
   是否需要 `.sldd`、是否需要自定义库（`lib/`）。
2. **搭建模型**（经 MCP `matlab_*` 工具，遵守下方坑清单）：
   - `new_system` → `save_system`（或加载现有模型改）→ 加块连线；
   - 教学导向：块/信号/子系统命名清晰可读，必要时加注释块说明意图。
3. **整理布局** → `save_system`（`arrangeSystem` 仅保底，最终美观度靠用户手工调整）。
4. **自检**：重新 `load_system` 无警告（尤其库链接警告会直接导致导出失败）；
   `find_system` 确认结构完整；只读操作结束必须 `close_system(mdl, 0)`。
5. **暂停等用户调整布局**：告知用户"模型已生成，请手动调整布局，确认后我再提交"。
   此阶段**绝不自动 commit**（见硬性约定 6）。
6. **用户确认后提交并发布**（见下节），发布后再考虑文档侧工作（由用户级 skill
   `simulink-docs-gen` 负责，本 skill 不管 MkDocs）。

## 发布流程（tag → 导出 → CSV）

`GenerateWebview` **只认 tag**：从临时 git worktree 导出 tag 快照，
**未提交/未打 tag 的改动一律不可见**。顺序必须是：

```text
git add <主题文件夹>; git commit -m "<说明>"
git tag -a V0.0.3 -m "release V0.0.3"      # 版本号顺延
```

然后在 MATLAB（仓库根目录为 cwd）：

```matlab
GenerateWebview            % 无参：用 HEAD 上的 tag（无 tag 则报错）
GenerateWebview('V0.0.3')  % 或显式指定已有 tag
```

脚本自动完成：导出全部非 lib 的 `.slx` → `WebView/{tag}/{model}.zip`
（zipped，自动解压）→ 导出 `.sldd` 参数 CSV → 调 `gen_model_path_csv.py`
生成 `WebView/webview_links/{tag}.csv`（三列 `Model Path,URL,Webview URL`，
首行 `#` 注释）→ 刷新 `WebView/index.html` 导航页与参数 HTML 页 →
**内置验证**（CSV 出现模型中不存在的 ghost 路径 → 整体 error）。

### 验证清单（导出后必查）

- [ ] MATLAB 输出末尾有 `Export verification passed.`
- [ ] `WebView/{tag}/` 下每个模型有 `{model}.zip` + 解压目录（含 `webview.html`）
- [ ] `webview_links/{tag}.csv` 覆盖所有导出模型及其可见子系统
- [ ] 浏览器打开 `WebView/index.html` 能看到新版本与模型链接
- 说明：slwebview **设计上跳过 linked/masked 子系统**，CSV 缺这些行属正常
  （验证阶段仅打印 info，不报错）；但"模型在 CSV、路径不在模型"是致命错误。

### 版本号规则

`V{主}.{次}.{补丁}`（如 `V0.0.1` → `V0.0.2`）。新增/修改示例内容 → 补丁号 +1；
仅改脚本工具链也打新 tag（导出产物与 tag 一一对应）。

## MATLAB 操作坑清单（R2021b 实战验证）

1. MCP 单条命令小批量执行防超时；疑似挂起先 `disp('alive')` 探活。
2. `load_system` 前先 `addpath` 主题目录及其 `lib/`，否则自定义库块
   （如 DelayOnOff）链接解析失败 → 导出直接 FAIL。
3. `find_system` 穿透 Mask 必须加 `'LookUnderMasks','all'`；
   不跟进库链接用 `'FollowLinks','off'`。
4. 块名可含换行：任何输出/写 JSON 前 `strrep(nm, newline, ' ')`。
5. Mask 参数读取用 `MaskStyleString` / `MaskValueString` / `MaskPrompts`
   （`MaskTypes`/`MaskValues`/`MaskParameters` 在 R2021b 对 SubSystem 不存在）。
6. Stateflow 一律 `rt = sfroot` 后按 `Path` 前缀过滤模型；历史结点 =
   `Stateflow.Junction` 且 `Type == 'HISTORY'`（`Stateflow.HistoryJunction`
   查找返回空，别用）；Simulink Function 子图需从父 chart 路径拼全名。
7. Simscape 块参数走 `get_param(blk,'DialogParameters')` → 逐 field 取值
   （mask 参数名可能与对话框显示不一致）。
8. 修改并保存模型后才算完成——导出走 tag 快照，**忘了 commit/tag 是最常见故障**。
   但 commit 时机遵守硬性约定 6：自动生成的模型等用户调完布局确认后再提交。
9. 只读探索绝不 `save_system`；结束 `close_system(mdl, 0)`。
10. **库路径类别名内含换行**：`add_block` 用
    `sprintf('simulink/Ports &\nSubsystems/Function-Call\nGenerator')`；
    Stateflow Chart 用 `sflib/Chart`（不是 `simulink/User-Defined
    Functions/Chart`）。
11. **库模板自带内容先清**：Subsystem 库块自带 `In1→Out1` 直通线；
    Simulink Function 模板自带 `u→y` 占位线——搭内部实现前先删，
    否则块名冲突 / "端口已占用"。
12. **Simulink Function 签名**：设 TriggerPort 的 `FunctionPrototype`
    参数（如 `'y = scaleadd(u1,u2)'`）一步到位（改块名/端口名不更新签名）。
    Function Caller 原型参数名须与定义一致，且非源块 **SampleTime 必须 -1**
    （调用速率靠输入信号 ZOH 离散化；同理 C Caller 拒绝连续采样时间）。
13. **函数调用触发口连线必须端口句柄**：`get_param(sub,'PortHandles').Trigger`
    （`'blk/2'` 字符串寻址不到，数据口与触发口编号混叠）；chart 的函数调用
    输出事件同样从 `PortHandles.Outport` 取句柄连线。
14. **bind 对象列表每行一个**：`bind: e, d;` 逗号形式被当表达式**无声失效**
    （held_reset 曾中招，V0.0.5 修正）。`StatesWhenEnabling=reset` 只在
    "重新使能"时生效——FC Generator 持续调用下无效，需 Stateflow bind
    制造使能周期。
15. **Stateflow 标签多行**必须 `sprintf('A\nentry: ...;')` 真换行
    （单引号里 `\n` 是字面量，解析必炸）。默认转移：Transition 只设
    Destination，几何用 DestinationEndPoint/MidPoint/SourceEndPoint
    从状态正上方垂入（`DestinationOClock = 12`）。
16. **信号日志 DataLogging 设在端口句柄**（线没有该参数）；从未执行的
    子系统日志**静默缺失**——判执行用 To Workspace 临时块 +
    `close_system(mdl,0)` 不保存，或 held-swap 法（临时改 held 看输出
    是否递增）。
17. **外部 C**：Simulation Target 参数族 `SimUserSources` /
    `SimUserIncludeDirs` / `SimCustomHeaderCode` / `SimParseCustomCode`
    （完整名单可查安装目录对话框 XML `Simulink.SFSimCC.xml`）；LCT spec
    字段是 `OutputFcnSpec` 且必须带等号 `'double y1 = f(double u1)'`
    （`OutputFcnDef`/无等号均报错），生成/编译落在 cwd，脚本先 cd 模型
    文件夹；coder.ceval 输出先 `y = 0` 预分配（否则报无法推断输出类型）；
    LCT 的 mex 需模型文件夹在 path 上才能仿真。
18. **探针脚本纪律**：`mfilename('fullpath')` 在临时目录脚本里返回 temp
    路径（构建脚本一律写绝对仓库路径）；`addpath` 过的文件夹结束必须
    `rmpath`，否则 GenerateWebview 时同名模型互相 shadow。

## 相关 skill 分工

- **本 skill**：模型仓库侧——搭模型、整理布局、打 tag、导出 webview、验证 CSV。
- 用户级 `simulink-docs-gen`：MkDocs 文档侧——把 `{tag}.csv` 拷入 docs、
  `<simulink path>` 标记、缓存 JSON 提取、文档撰写与 build 验证。
