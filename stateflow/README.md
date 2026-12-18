# Stateflow 示例

本目录存放 Stateflow 状态机示例模型（MATLAB R2021b），
全部内容集中在 `stateflow_example.slx` 一个模型文件中：
根层平铺多个 Chart 块，**每个 Chart 演示一个知识点**，互相独立、可单独阅读。
输入端口默认悬空（运行时按 0 处理），无需外部信号即可仿真。

## 模型清单

| Chart / 对象 | 演示知识点 |
|---|---|
| `Chart` | 数据驱动的状态机（无事件），en/during/exit 动作、连接点分流 |
| `Chart1` | MATLAB 动作语言写法（与 C 动作语言对照） |
| `Chart3` | 无状态的纯连接点（Junction）流图逻辑 |
| `SimpleStateMachine` | 最简 A/B/C 三态状态机 + 转移标签语法 |
| `NestedStateMachine` | 嵌套层级状态机（B 内含 Ba/Bb/Bc 子状态） |
| `ParallelStateMachine` | 并行（AND）分解、区域间共享数据协作 |
| `HistoryState` | 历史结点（退出再进入恢复上次子状态） |
| `EventTest` | 事件的输入/输出：Send/Receive 子系统，跨 chart 事件线 |
| `GraphicFunction` | 图形函数（Graphical Function）定义与调用 |
| `SimulinkFunction` | Simulink Function 定义与调用 |
| `LocalEvent` | （空壳预留，无内容） |
| `BindEvent` | **bind 动作：事件与数据的所有权声明** |
| `BindFuncCall` + `FuncCallCounter` | **bind 动作：函数调用子系统的生命周期绑定** |

## Stateflow 建模方式速览

- **状态（State）**：标签 = `名称 + 动作`。四类动作 + on/bind：

  ```
  Run
  entry: x = 0;        进状态时执行一次（缩写 en）
  during: x = x + 1;  状态激活且无有效转移时执行（缩写 du）
  exit:   x = 0;      出状态时执行（缩写 ex）
  on evGo: ...;        收到事件 evGo 时执行
  bind: E;            静态权限声明（见下文 bind 专节）
  ```

- **转移（Transition）**：标签语法 `事件 [条件] {条件动作} / 转移动作`，
  各段均可省略。**事件触发器裸写在最前（`evGo`），
  数据条件才用方括号（`[GoCmd > 0.5]`）**——把事件名写进方括号会解析失败。
- **触发方式**：数据条件（如 `trigger_A2B` 输入 > 0.5）、事件（Input 事件端口唤醒
  chart）、默认转移（default，无标签）三种。
- **动作语言**：本库以 C 动作语言为主（`Chart1`/`Chart3` 用 MATLAB 动作语言）。
  注意 **C 动作语言没有 if/for 语句**——条件执行用转移条件、`?:` 三元表达式或
  事件驱动表达；MATLAB 动作语言才有 if/end。
- **层次结构**：状态可嵌套（OR 子状态）或并行（AND 分解，虚线框区域同时激活）；
  并行区域间通过共享数据（如 `ParallelStateMachine` 的 `i`）协作。
- **事件（Event）**：`Local`（chart 内部广播）、`Input`（Simulink 触发端口唤醒
  chart，见 `EventTest/RsvEvent`）、`Output`（从 chart 广播给 Simulink 侧，
  trigger 默认 `Function call`，见 `EventTest/SendEvent` 与 `BindFuncCall`）。

## 通用端口含义

| 端口类型 | 产生条件 | 说明 |
|---|---|---|
| 数据输入端口 | Input data | 悬空时运行按 0；条件转移常用 `> 0.5` 判真 |
| 触发端口（Trig） | Input event | 由 Simulink 信号沿/函数调用唤醒 chart |
| 数据输出端口 | Output data | 状态值/计数结果，常以 `sm`、`state` 命名编码状态 |
| 函数调用输出端口 | Output event（Function call） | 驱动 Simulink 侧函数调用子系统 |

---

## 各模型说明

### 1. Chart — 数据驱动的状态机（无事件）

Off / Wait / On 三个主状态 + Default、DoSomeThing 辅助状态，
6 个连接点组成分流逻辑；16 条转移全部由数据条件驱动
（`OnTrigger`、`OffTrigger`、`WaitTrigger`、`Test1Tigger`、`Test2Tigger` 输入），
无任何事件。`sm` 输出编码当前状态（0/1/2/3/4）。
演示"不用事件、纯数据条件"也能写完整状态机。

### 2. Chart1 — MATLAB 动作语言

Start / Stop 两态最简状态机，动作语言为 **MATLAB**
（`en: if a == 1 ... end` —— MATLAB 动作语言支持 if/end，C 动作语言不支持）。
与 `Chart` 对照学习两种动作语言的差异。

### 3. Chart3 — 无状态纯连接点流图

Chart 里**一个状态都没有**：7 条转移 + 6 个连接点构成决策流图，
`[OK]{out_1 = true}`、`{ out = false; }`、`{ out = true; }` 按逻辑分支输出。
演示 Stateflow 也可当流程图（flow chart）用。

### 4. SimpleStateMachine — 最简三态状态机

A / B / C 三态互切（`trigger_A2B` 等输入条件），
每态 `en: state = n;` 编码、`du: tmp_X++` 计数、`ex:` 清零。
其中一条转移标签带注释 `{/* 跳转指令（不建议使用） */}`，
说明条件动作里塞业务逻辑不是好习惯。

### 5. NestedStateMachine — 嵌套层级

顶层 A / B / C，**B 内部再嵌套 Ba / Bb / Bc 子状态**
（`Trigger_Ba2Bb`、`Trigger_Bb2Bc`、`Trigger_bc2C` 驱动）。
外层 `en:` 进入时 `state = 10`，子层分别 `state = 11/12/13`——
层次状态机用一套 `state` 输出就能体现"父态 + 子态"。

### 6. ParallelStateMachine — 并行分解

`Trigger` 与 `SM` 两个虚线区域**同时激活**。
Trigger 区 `during: i = i + 1;` 累加共享数据 `i`，
SM 区 A/B/C 以 `[i > 1]`、`[i > 5]`、`[i > 8]` 为条件独立切换——
并行区域间不靠事件、靠共享数据协作。

### 7. HistoryState — 历史结点

Init / On / Off，On 内嵌 Level1/2/3 三层。
**历史结点**记录退出 On 时的活动子层：
从 On → Off → On 后直接回到**上次的 Level**，
而不是 Level1（`DerectLevel3` 提供直达第 3 层的对照路径）。

### 8. EventTest — 事件的发送与接收（子系统）

EventTest 子系统内含两个子 chart，演示事件跨 Simulink 信号线传递：

- **SendEvent**：Off/On 两态；On 的 `en:` 里广播**输出事件**
  `SendOnTriggerEvent`（Output scope），从 chart 输出端口引出。
- **RsvEvent**：Level1/2/3 三态；**输入事件** `GetTriggerEvent`
  挂在 chart 的**触发端口**上，`LevelUp/LevelDown` 数据条件决定升降级。
- 子系统内一条事件信号线把 SendEvent 的输出端口接到 RsvEvent 的触发端口——
  一个 chart 的输出事件唤醒另一个 chart。

### 9. GraphicFunction — 图形函数

A/B/C 状态机内定义两个**图形函数**（Stateflow.Function）：
`GraphFunc()`（无参）与 `FuncAdd(a, b)`（`c = a + b`），
B 的 `during:` 中调用并输出 `Out_2` / `Out_3`。
图形函数用流程图的形式定义可复用的函数体。

### 10. SimulinkFunction — Simulink Function

同款 A/B/C 状态机，B 的 `during:` 调用 **Simulink Function**
`SimuFunc(tmp_A, tmp_B, tmp_C)` 输出 `Out_1`；
函数实现体在子图 `SimulinkFunction/SimuFunc` 中（用 Simulink 块搭建）。
与图形函数对照：Simulink Function 可以直接使用 Simulink 库块。

### 11. LocalEvent — 空壳预留

当前无状态、无事件、无数据的空 chart，占位保留。

---

## bind 动作专节（BindEvent / BindFuncCall）

`bind` 是状态的第四种动作类型，**静态的权限声明**——不执行任何东西，
而是把对象（事件/数据）的**部分权限**收归绑定状态及其子层次，编译期生效，
违反直接**编译报错**（不必等仿真）。

### 12. BindEvent — 事件与数据的所有权

```
Owner                                   Listener
entry: ownerCount = 0; sm = 1;           entry: listenerSm = 1;
on GoCmd: send(evGo, Owner);            during: countOut = ownerCount;
on evGo: ownerCount = ownerCount + 1;
     sm = 2;
bind: evGo;       ← 事件所有权
bind: ownerCount; ← 数据所有权
```

R2021b 实测语义：

| 声明 | 绑定状态层次内 | 外部区域 |
|---|---|---|
| `bind: evGo;`（事件） | 可广播、可用 `on evGo:` 响应 | **广播与监听都非法**（转移触发器 / on 动作一律编译报错）——事件完全私有 |
| `bind: ownerCount;`（数据） | 可写 | **只可读**——Listener 读出至 `countOut` 即合法，写入则编译报错 |

- R2021b 的 `bind:` 对象列表**不支持逗号**（`bind: e, d;` 会被当表达式解析、
  无声编译失败），**必须每行一个对象**（新版 Stateflow 才支持逗号）。
  实战中招案例见 [`../function_call/README.md`](../function_call/README.md)
  的 held/reset 专节（held_reset_example 曾因逗号写法致第二个事件不触发，
  V0.0.5 修正）。
- `bind: 数据;` 会带一条 "action with no side effect" 警告，
  属 R2021b 解析器固有提示，不影响编译与仿真。
- 并行分解才真正体现 bind 的价值：区域同时激活时，
  事件/数据的"写权限"隔离防止互相踩踏。

### 13. BindFuncCall + FuncCallCounter — 函数调用子系统绑定

`Run` 状态 `bind: E;` 绑定**函数调用输出事件** `E`
（Output scope，trigger = Function call），
`during: E;` 在 Run 激活期间每步调用一次 FuncCallCounter：

- **子系统的使能/失能完全跟随绑定状态**：进入 Run → 使能；
  切到 Stop → **立即失能**（E 同时不再被广播）；
  重新进入 Run → Trigger Port 按 `States when enabling = reset`
  **从零重计**（本例计数器每次调用 +1）。
- 不写 bind 时，函数调用子系统由整个 chart 的活动控制（chart 醒着就使能）；
  bind 把控制粒度收紧到单个状态——设备/算法"只在特定工作模式运行"用它最合适。
- 事件线从 chart 的函数调用输出端口连到子系统的触发端口。
- `States when enabling`（held/reset）与 `Output when disabled`（held/reset）
  这两个 Trigger Port 设置**只在子系统被 bind 后才有意义**。

---

## 二次开发提示（脚本搭模型，R2021b 实测）

- 新建 Chart 块用库路径 `sflib/Chart`（不是 `simulink/User-Defined Functions/Chart`）。
- Stateflow 对象用构造函数：`Stateflow.Data(c)` / `Stateflow.Event(c)` /
  `Stateflow.State(c)` / `Stateflow.Transition(c)`，随后设 `Name`/`Scope`/`LabelString`。
- 多行标签用 `sprintf('A\\nentry: ...;')` 生成真实换行。
- **转移几何**：普通转移只赋 `Source`/`Destination`（官方最简），**不要**对
  SourceOClock/DestinationOClock 抱期望（手工画线的值是非整数，赋值不可靠）；
  端点吸附受默认几何影响，**顶层状态水平大间隙并排**最稳；
  普通转移赋了 Source 后 `SourceEndpoint` 不可再设
  （仅 default 转移可显式设源端点，`OClock = 0` 即 12 点钟）。
- **C 动作语言无 if/for**（写了会无声 Parsing failed）；MATLAB 动作语言才有。
- **绑定事件是全私有的**：外部区域连"监听"都会编译报错，
  跨区域协作请走"读绑定数据"路线（`during: countOut = ownerCount;`）。
- 广播建议用定向形式 `send(evGo, Owner)`，可消除"Undirected broadcast"警告；
  有输入事件的 chart 开启 `ExecuteAtInitialization` 消除初始化告警。
- 带输入事件的 chart 属性 `c.ExecuteAtInitialization = true`。
- Simulink 注释（annotation）用 `Simulink.Annotation('模型名/文本')` 创建，
  文本过长会失败；**删除务必按文本前缀精确匹配**——
  `find_system(mdl,'FindAll','on','Type','annotation')` 匹配的是全模型注释。
- 探针实验模型记得 `close_system(mdl,0)` 清理，别留在仓库根。
- 函数调用与外部 C 集成的脚本坑（TriggerPort 句柄连线、库路径换行、
  Simulink Function 签名、SimUser* 自定义代码参数族、LCT spec 格式、
  信号日志端口句柄等）主页在
  [`../function_call/README.md`](../function_call/README.md) 末节。
