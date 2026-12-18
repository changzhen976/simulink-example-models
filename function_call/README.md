# Simulink 函数调用示例

本目录存放函数调用主题示例模型（MATLAB R2021b）。
函数调用体系分三层，由 7 个模型覆盖：

1. **函数调用子系统**（Function-Call Subsystem）：触发式执行，信号驱动；
2. **Simulink Function**：定义一次、多处调用，调用方与被调方解耦；
3. **外部 C 函数**：C Caller 块 / Legacy Code Tool / coder.ceval 三种集成途径。

组织方式：根层主示例 `func_call_example.slx` 演示第 1 层基础用法，
其余每个子文件夹一个知识点，文件夹内含 `.slx`、外部 C 源码（如有）
与 `build_*.m` 复现脚本（脚本搭模型，可重跑重建）。

## 模型清单

| 模型 | 文件夹 | 演示知识点 |
|---|---|---|
| `func_call_example` | 根层（主示例） | Function-Call Generator 与 Stateflow 事件两种触发源、使能/触发子系统对照 |
| `simulink_function_example` | `simulink_function/` | Simulink Function 定义 + Function Caller 多速率调用 + Stateflow during 动作调用 |
| `held_reset_example` | `held_reset/` | FC 子系统 StatesWhenEnabling(held/reset) 语义 + Stateflow **bind** 使能周期 |
| `fc_split_example` | `fc_split/` | Function-Call Split 多路触发与触发顺序 |
| `c_caller_example` | `c_caller/` | **C Caller 块**直接调用外部 C 函数 |
| `legacy_code_example` | `legacy_code/` | **Legacy Code Tool** 把存量 C 函数封装成 S-Function 块 |
| `ceval_example` | `coder_ceval/` | **MATLAB Function 块 + coder.ceval** 调用外部 C 函数 |

版本：V0.0.4 发布前 4 个模型；V0.0.5 增加外部 C 三模型并修正
`held_reset_example` 的 bind 写法（见专节）。

## 函数调用机制速览

- **函数调用子系统**：子系统内放 TriggerPort（TriggerType = `function-call`），
  触发端口收到函数调用信号时执行一拍。触发源可以是 Function-Call Generator
  （周期调用）、Stateflow 函数调用输出事件（事件驱动）或 S-Function。
  **函数调用信号不能直接分叉**，多路必须经 Function-Call Split 块。
- **Simulink Function**：`simulink/User-Defined Functions/Simulink Function` 块
  定义函数（内部用普通 Simulink 块搭实现），签名由 TriggerPort 的
  `FunctionPrototype` 参数描述。调用方两种：Function Caller 块
  （声明同样的函数原型，**采样时间必须 -1 继承**，实际速率跟随输入信号），
  或 Stateflow 状态动作里直接写函数调用语法。
- **外部 C 函数**：三种途径各有定位——
  C Caller 块（模型登记源码，块声明原型，适合新集成）；
  Legacy Code Tool（把存量函数包成 S-Function，工程遗留代码最常用）；
  coder.ceval（算法在 MATLAB Function 块里、个别运算下沉到 C）。

---

## 各模型说明

### 1. func_call_example — 两种触发源 + 三类条件子系统对照

- `FC Gen1`（Function-Call Generator，0.1s 周期）→ 触发 `CALL1`
  （函数调用子系统，内部 Add，输出 = 2×计数输入）；
- `Chart`（Idle/Run 两态，`[u > 0.5]{callEvt;}`）→ 函数调用输出事件
  `callEvt` → 触发 `CALL2`（内部 Product，输出 = 输入平方）；
- 对照组：`ENABLE1`（使能子系统，Step 0.2s 使能）、`TRIG1`
  （上升沿触发子系统，Pulse 0.2s）；
- 激励统一用 `Counter Limited` 计数器，Scope1 观察 CALL1/CALL2，
  Scope2 观察能/触发对照。

### 2. simulink_function_example — 定义一次，三处调用

- `FuncDef` 定义 `y = scaleadd(u1, u2)`（实现 `y = 2*u1 + u2`）；
- `CallerA` / `CallerB` 两个 Function Caller 用**不同输入、不同离散速率**
  （ZOH 0.1s / 0.2s）调用同一函数——函数无需复制，速率跟随调用方；
- `ChartCall` 的 `Run` 状态 `during: y = scaleadd(u, 0.5);`
  演示 Stateflow 侧调用；
- 三路输出进同一 Scope 对比。**注意**：Function Caller 非源块
  不允许显式采样时间（必须 -1 继承），要 0.1s 调用就把输入信号
  用 ZOH 离散化到 0.1s。

### 3. held_reset_example — 状态语义与 bind（专节见下）

`ChartCtl`（Idle/Work 两态，脉冲 0.4s 驱动切换）的 Work 状态：

```
Work
entry: call1;
call2;
bind: call1;
bind: call2;
```

`call1` / `call2` 是函数调用输出事件，分别触发结构相同的累加器
FC 子系统 `HELD` 与 `RESET`（内部 Unit Delay 反馈，y = 1 + z⁻¹(y)），
仅 TriggerPort 的 `StatesWhenEnabling` 不同（held / reset）。
实测输出：**HELD = 1,2,3,4,5,6 持续累加；RESET 每个激活窗都回到 1**。

### 4. fc_split_example — 多路触发与顺序

`FCGen`（0.1s）→ `FCSplit`（2 输出）→ 分别触发 `StepA`（计步器
yA = 1 + z⁻¹(yA)）与 `StepB`（yB = yA + 1，数据输入取自 StepA 输出）。
实测 **yB = yA + 1 全程成立**：Split 按输出端口顺序在同一拍内
先触发分支 1 再分支 2，StepB 读到的是 StepA **本拍**的新值——
若顺序相反则会读到上拍值。数据信号分支直接连线即可，
**函数调用信号分支必须走 FCSplit**（直接分叉编译报错）。

### 5. c_caller_example — C Caller 块

- C 源码 `c_ext.c/h`：`double c_gain_offset(double u)`，y = 2.5u + 1；
- 模型 **Simulation Target 自定义代码** 登记：`SimUserSources`（源文件）、
  `SimCustomHeaderCode`（`#include` 声明）、`SimUserIncludeDirs`（头文件目录）、
  `SimParseCustomCode`（函数解析开关）；
- C Caller 块设置 `FunctionName` 后 Simulink 解析出函数端口；
  仿真时自动生成 S-function wrapper 并连同 c_ext.c 一起编译
  （需要本机 C 编译器，此处 MinGW64）；
- C Caller 块**不接受连续采样时间**（自定义代码未声明确定性），
  输入用 ZOH 离散化——与 Function Caller 同款约束。

### 6. legacy_code_example — Legacy Code Tool

- 存量 C 函数 `c_lpf.c/h`：一阶低通 `y += 0.15*(u - y)`，
  **滤波器状态保存在 C 静态变量里**；
- 三步工作流（`build_legacy_code_example.m` 可复现）：

  ```matlab
  def = legacy_code('initialize');
  def.SFunctionName = 'sfun_c_lpf';
  def.SourceFiles   = {'c_lpf.c'};
  def.HeaderFiles   = {'c_lpf.h'};
  def.OutputFcnSpec = 'double y1 = c_lpf(double u1)';   % 注意带等号
  legacy_code('sfcn_cmex_generate', def);   % 生成 sfun_c_lpf.c
  legacy_code('compile', def);              % 编译 sfun_c_lpf.mexw64
  legacy_code('slblock_generate', def, mdl);% 生成带 mask 的块加入模型
  ```

- 脉冲经低通后边沿变缓（高电平窗内输出饱和在 0.73 左右，到不了 1）；
- `sfun_c_lpf.c`（生成的 wrapper）一并入库供阅读；
  `*.mexw*` 被 .gitignore 排除——**新环境仿真前**先跑 build 脚本
  （或 `addpath` 模型文件夹，mex 需在路径上才能解析）。

### 7. ceval_example — MATLAB Function 块 + coder.ceval

- C 源码 `c_gain2.c/h`：`double c_gain_offset2(double u)`，y = 3u + 0.5；
- 同样登记在 Simulation Target 自定义代码；
- MATLAB Function 块脚本：

  ```matlab
  function y = call_c(u)
  %#codegen
  coder.cinclude('c_gain2.h');
  y = 0;  % 输出类型/尺寸预定义（Simulink 需要显式输出类型）
  y = coder.ceval('c_gain_offset2', u);
  ```

- **坑**：不给 `y` 预分配会报"cannot determine sizes and/or types of
  the outputs"；输出经指针返回的 C 函数（`void f(double u, double *y)`）
  用 `coder.ceval('f', u, coder.ref(y))` 写法。

---

## held/reset 与 bind 专节

**官方语义（关键）**：TriggerPort 的 `States when enabling`（held/reset）
**只在子系统"从禁用状态重新使能"时生效**——

- Function-Call Generator 等持续调用源**不会产生 disable/enable 周期**，
  此时设 reset **没有任何效果**（实测：累加器照常 1,2,3,4...）；
- 想让 reset 生效，必须制造使能周期：**Stateflow 的 `bind:` 把函数调用
  事件绑定到状态**——绑定状态激活期间子系统使能，退出状态时失能，
  再进入时按 held（保持）/ reset（归零）处理内部状态。

**bind 写法（R2021b 实测坑）**：对象列表**不支持逗号**——
`bind: call1, call2;` 会被当表达式解析、无声失效；
**必须每行一个对象**：

```
bind: call1;
bind: call2;
```

本例曾因逗号写法中招（症状：第二个事件不触发、被调子系统日志静默缺失），
V0.0.5 修正。

**验证方法论**（区分"每窗执行+重置"与"只执行过一次"）：
临时把 reset 改成 held 再仿真——输出变成递增即证明每窗都在执行；
或用 To Workspace 块读输出（DataLogging 对从未执行的子系统会**静默缺失**，
不能作为"没执行"的证据）。

---

## 二次开发提示（脚本搭模型，R2021b 实测）

> Stateflow 标签/转移/动作语言类坑的主页在
> [`../stateflow/README.md`](../stateflow/README.md)，
> Simscape 物理端口（LConn/RConn）序表在
> [`../simscape/README.md`](../simscape/README.md)——
> 本节只保留函数调用与外部 C 专属条目，通用条目已去重指向。

- **Simulink Function 签名**：直接设 TriggerPort 的 `FunctionPrototype`
  参数（如 `'y = scaleadd(u1, u2)'`），函数名/参数端口名会**自动生成**；
  手工改名 TriggerPort/ArgIn 不会更新签名。
- **库模板自带内容**：Subsystem 库块自带 `In1→Out1` 直通线
  （held_reset / fc_split 的子系统都是先删掉它再搭内部）；
  Simulink Function 模板同理自带 `u→y` 占位连线，不删会报"端口已占用"。
- **Function Caller**：原型参数名必须与定义一致（报
  "must use consistent names"）；非源块 SampleTime 必须 `-1`。
- **触发端口连线**：函数调用触发口**不能按 `子系统/2` 字符串寻址**
  （数据口与触发口编号混叠），必须用端口句柄：
  `add_line(mdl, srcPort, get_param(sub,'PortHandles').Trigger)`。
  Chart 的函数调用输出端口同理从 `PortHandles.Outport` 取。
- **库路径带换行**：`Ports & Subsystems` 等库类别名内含换行符，
  `add_block` 用 `sprintf('simulink/Ports &\nSubsystems/Function-Call\nGenerator')`。
  Stateflow Chart 用 `sflib/Chart`。
- **C Caller / ceval 的自定义代码参数**（对话框 XML `Simulink.SFSimCC.xml`）：
  `SimUserSources` / `SimUserIncludeDirs` / `SimCustomHeaderCode` /
  `SimParseCustomCode`；设完后 `set_param(mdl,'SimulationCommand','update')`
  触发解析。绝对路径会存进 .slx，换机器跑各文件夹的 `build_*.m` 重建。
- **Legacy Code Tool**：spec 字段是 `OutputFcnSpec`（不是老文档的
  `OutputFcnDef`），格式必须带等号 `'double y1 = c_lpf(double u1)'`；
  生成/编译落在当前目录，脚本里先 `cd` 到模型文件夹。
- **Stateflow 标签多行**：必须 `sprintf('A\n...')` 真换行（单引号字符串里
  的 `\n` 是字面量）；标签语法、动作语言等详见
  [`../stateflow/README.md`](../stateflow/README.md)。
- **默认转移**：`Transition` 只设 `Destination` 即成默认转移，
  几何用 `DestinationEndPoint`/`MidPoint`/`SourceEndPoint` 定成从状态
  正上方垂入（`DestinationOClock = 12`）；普通转移的几何注意事项见
  stateflow README 同名节。
- **信号日志**：`DataLogging` 设在**端口句柄**上
  （`set_param(get_param(blk,'PortHandles').Outport(1), 'DataLogging','on')`），
  线句柄没有这个参数。
- 仿真探针脚本结束务必 `close_system(mdl, 0)` 丢弃临时改动；
  `addpath` 过的模型文件夹记得 `rmpath`，否则 webview 导出时
  同名模型会互相 shadow。
