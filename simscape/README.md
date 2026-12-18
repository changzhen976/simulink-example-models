# Simscape 物理建模示例

本目录存放 Simscape 物理建模示例模型（MATLAB R2021b），按主题分文件夹组织，
每个模型都是自包含的，可直接打开运行并观察 Scope 波形。

## 模型清单

| 文件夹 | 模型 | 物理域 | 演示知识点 |
|---|---|---|---|
| `./` | `simscape_example.slx` | 电气 | RLC 电路 + 受控电压源 + PS-Simulink 接口 |
| `rectifier/` | `rectifier.slx` | 电气 | 二极管半波整流 + RC 滤波（非线性元件） |
| `translational_mech/` | `spring_mass_damper.slx` | 平移机械 | 质量-弹簧-阻尼二阶系统、力源与运动传感 |
| `rotational_mech/` | `gear_inertia.slx` | 旋转机械 | 齿轮箱减速、扭矩/转速变换、功率守恒 |
| `dc_motor/` | `dc_motor.slx` | 电气 + 旋转机械 | 换能器实现电-机耦合、反电动势、启动电流冲击 |
| `thermal/` | `thermal_network.slx` | 热 | 热容/热阻网络（与 RC 电路类比） |
| `hydraulic/` | `hydraulic_cylinder.slx` | 液压 + 平移机械 | 节流孔、理想液压缸、液-机耦合 |

## Simscape 建模方式速览

与 Simulink 的因果信号流不同，Simscape 采用**非因果物理网络**建模：

- 组件之间用**物理端口**（conserving port）连线，连线双向传递能量，
  不区分输入/输出；求解器根据"穿过变量 × 跨越变量"（如 电流×电压、力×速度、
  热流×温差、流量×压差）自动建立并求解网络方程。
- 每个物理网络必须包含一个 **Solver Configuration** 块。
- 每个域需要一个**参考件**（零位点）：`Electrical Reference`、
  `Mechanical Translational/Rotational Reference`、`Thermal Reference`（绝对零度）、
  `Hydraulic Reference`（零表压）。
- Simulink 信号 ↔ 物理量之间通过 **PS-Simulink / Simulink-PS Converter** 转换，
  转换器上指定单位（V、N、rad/s、degC、m 等）；传感器输出的是物理信号（PS），
  需经 PS-Simulink 转换后才能进 Scope。
- 多个域的模型（如 dc_motor）通过**换能器**块自然耦合，无需手工传递变量。

## 通用端口含义

| 域 | 端口标签 | 含义 |
|---|---|---|
| 电气 | `+` / `−` | 器件两端子，电流从 + 流向 − 为正方向 |
| 平移机械 | `R` | 杆端 / 运动端（测量或输出力的作用点） |
| 平移机械 | `C` | 壳体端 / 基准端（常接机械参考件） |
| 旋转机械 | `R` / `C` | 转子端 / 机壳端 |
| 齿轮 | `B` / `F` | 基端（输入轴）/ 跟随端（输出轴） |
| 热 | `A` / `B` | 热节点，热流从 A 流向 B 为正，温差点为 T(A)−T(B) |
| 液压 | 油口（A/B） | 液压节点，正流量流入为正，压力为表压（相对 Hydraulic Reference） |
| 信号源 | `S` | 物理信号（PS）输入，接 Simulink-PS 转换器输出 |
| 传感器 | `V`/`i`/`v`/`x`/`w`/`T`/`p` 等 | 物理信号（PS）输出，接 PS-Simulink 转换器 |

---

## 各模型说明

### 1. simscape_example.slx — 电气基础：RLC 电路

最简单的 Simscape 入门：`Step` 信号经 Simulink-PS 转换后驱动
**受控电压源**（Controlled Voltage Source，其输出电压由 PS 输入 S 决定），
激励 R-L-C 串联电路；**电压传感器**测量元件电压，经 PS-Simulink 转换进 Scope。

| 块 | 端口 | 说明 |
|---|---|---|
| Controlled Voltage Source | `S`（PS 输入）、`+`/`−` | 把 PS 信号变成电压源输出 |
| R / L / C | `+`/`−` | 串联无源元件 |
| V Sensor | `+`/`−`（接被测两端）、`V`（PS 输出） | 电压测量 |
| Electrical Reference | 单端 | 电路零电位（地） |

观察：二阶 RLC 的阶跃响应（过阻尼/欠阻尼取决于参数）。

### 2. rectifier/rectifier.slx — 电气：半波整流 + RC 滤波

交流电压源（10V / 10Hz）→ **二极管**（只允许正半周导通，Vf=0.6V）→
**电容** 1000µF 与 **负载电阻** 1kΩ 并联。电容在导通期储能、截止期经负载放电，
把交流变换为带纹波的直流。

| 块 | 端口 | 说明 |
|---|---|---|
| AC Voltage Source | `+`/`−` | 正弦电压，参数为幅值/频率/初相 |
| Diode | `+`（阳极）/`−`（阴极） | 非线性单向导通，Vf 导通死区、Ron 导通电阻 |
| Capacitor / Resistor | `+`/`−` | 滤波电容 / 负载 |
| V Sensor ×2 | `+`/`−`、`V` | 分别测电源电压与负载电压 |

观察（Scope 双通道）：电源为 ±10V 正弦；负载电压约 9V 直流带小幅纹波，
二极管导通角、电容充放电过程清晰可见。

### 3. translational_mech/spring_mass_damper.slx — 平移机械

`Step`（t=1s 时 0→10N）→ Simulink-PS（单位 N）→ **理想力源**，
作用在质量-弹簧-阻尼并联节点上；**运动传感器**输出速度 v 和位移 x。

| 块 | 端口 | 说明 |
|---|---|---|
| Ideal Force Source | `S`（PS 输入）、两个机械口 | 两端施加由 S 决定的力 |
| Mass | 单机械口 | 集中质量（自带速度状态） |
| Translational Spring / Damper | 两机械口 | 刚度 k / 阻尼系数 c |
| Ideal Translational Motion Sensor | `R`（测点）、`C`（基准）、`v`/`x`（PS 输出） | 测 R 相对 C 的速度与位移 |
| Mechanical Translational Reference | 单端 | 速度零基准（"机架"） |

参数：m=1kg、k=100N/m、c=10N/(m/s) → ωn=10rad/s、ζ=0.5（欠阻尼）。
观察：位移超调后稳定于 F/k=0.1m；速度先增后归零。

### 4. rotational_mech/gear_inertia.slx — 旋转机械

`Step`（0.5s 时 0→10N·m）→ **理想扭矩源** → **Gear Box**（ratio=10 减速）→
负载惯量 J=0.5 + 旋转阻尼 c=2。两端各一个转速传感器。

| 块 | 端口 | 说明 |
|---|---|---|
| Ideal Torque Source | `S`（PS 输入）、两个机械口 | 扭矩由 S 决定 |
| Gear Box | `B`（基端/输入轴）、`F`（跟随端/输出轴） | 理想定比齿轮：ω_B=ratio·ω_F，τ_F=ratio·τ_B |
| Inertia | 单口 | 集中转动惯量 |
| Rotational Damper | 两口 | 粘性阻尼 |
| Ideal Rotational Motion Sensor | `R`、`C`、`w`/`θ`（PS 输出） | 转速 / 角位移 |
| Mechanical Rotational Reference | 单端 | 转速零基准（"机座"） |

观察：稳态输出轴 100N·m/2 = 50rad/s、输入轴 500rad/s ——
转速降 10 倍、扭矩升 10 倍，功率守恒。

### 5. dc_motor/dc_motor.slx — 电气 ↔ 旋转机械耦合

用 **Rotational Electromechanical Converter**（理想换能器）当直流电机：
电气侧 24V 电源 + 电枢电阻 1Ω；机械侧转子惯量 J=0.01 + 阻尼 c=0.01。
换能定律：转矩 T=K·i、反电动势 E=K·ω（K=0.1）。

| 块 | 端口 | 说明 |
|---|---|---|
| Rotational Electromechanical Converter | `+`/`−`（电气）、`C`（机壳）、`R`（转子） | 一个块完成电→机能量转换 |
| DC Voltage Source | `+`/`−` | 参数 `v0` 设电压 |
| Current Sensor | `+`/`−`、`i`（PS 输出） | 串联测电枢电流 |
| 其余 | 同上 | 惯量/阻尼/参考/运动传感器 |

观察：启动瞬间 ω=0 无反电动势 → 电流冲击约 V/R=24A；
随转速上升 E=Kω 增大 → 电流回落，稳态约 12A、120rad/s。
反电动势由网络方程自动体现，无需手工建模。

### 6. thermal/thermal_network.slx — 热域

恒热流源 100W 注入节点 → 节点挂**热容** C=m·cp=20J/K →
经**热阻** 1K/W 散热到**恒温源**（环境 293.15K）。与 RC 电路完全类比：
热流源~电流源、热容~电容、热阻~电阻、温度~电压。

| 块 | 端口 | 说明 |
|---|---|---|
| Heat Flow Rate Source | `A`/`B` | 恒定热流从 A 注入 |
| Thermal Mass | `A` | 储热（温度状态量），参数 mass × sp_heat |
| Thermal Resistance | `A`/`B` | 导热热阻 [K/W] |
| Temperature Source | `A` | 恒温边界（理想环境） |
| Temperature Sensor | `A`、`B`、`T`（PS 输出） | 输出 T(A)−T(B) |
| Thermal Reference | 单端 | 绝对零度（0K）基准；传感器 B 口接它即输出绝对温度 |

观察：一阶升温曲线，τ=R·C=20s，稳态 20+100×1=120°C。

### 7. hydraulic/hydraulic_cylinder.slx — 液压 ↔ 平移机械耦合

恒压源 1MPa → **节流孔**（等效面积 3mm²）→ **Translational
Hydro-Mechanical Converter**（理想单作用液压缸，活塞面积 A=1e-3m²）→
推动质量 10kg + 弹簧 10kN/m + 阻尼 500N/(m/s)。

| 块 | 端口 | 说明 |
|---|---|---|
| Hydraulic Constant Pressure Source | 两个油口 | 恒定表压源 |
| Constant Area Hydraulic Orifice | 两个油口 | 固定节流孔，湍流公式 Q=Cd·A·√(2Δp/ρ) |
| Translational Hydro-Mechanical Converter | 液压口 + `C`（缸体）+ `R`（活塞杆） | F=p·A，q=A·v |
| Custom Hydraulic Fluid | 单油口接入网络 | 定义油液密度/粘度/体积弹性模量（可压缩性） |
| Hydraulic Reference | 单端 | 零表压基准（"油箱"） |

观察：活塞伸出，稳态推力 p·A=1000N 与弹簧平衡 → x=0.1m，速度/流量归零。

---

## 二次开发提示（脚本搭模型，R2021b 实测）

用 `add_line` 连接物理端口时使用 `块名/LConn#` / `RConn#` 序号，
PS（物理信号）端口同样计入 LConn/RConn。常见块的实测端口序：

| 块 | LConn | RConn |
|---|---|---|
| Solver Configuration | — | 1: 唯一端口 |
| 电阻/电容/二极管/电源等二端元件 | 1: `+` | 1: `−` |
| 电气参考 | 1: 唯一端口 | — |
| Voltage/Current Sensor | 1: `+` | 1: PS 输出；2: `−` |
| Ideal Force/Torque Source | 1: 机械口 | 1: `S`（PS 输入）；2: 机械口 |
| Ideal Translational/Rotational Motion Sensor | 1: `R` | 1: `C`；2/3: PS 输出（v/x、w/θ） |
| Rotational Electromechanical Converter | 1: `+`；2: `R`（转子） | 1: `−`；2: `C`（机壳） |
| Thermal Reference / Thermal Mass | 1: 唯一端口 | — |
| Temperature Sensor | 1: `A` | 1: `B`；2: PS 输出 `T` |
| Translational Hydro-Mechanical Converter | 1: 机械口；2: 液压口 | 1: `R`（活塞杆） |

注意：传感器的 PS 输出占哪个序号因块而异（如电压传感器在 RConn1、
温度传感器在 RConn2），不确定时先试连，域不匹配会直接报错。

脚本建模通用坑（库路径换行、端口句柄连线、Stateflow 标签换行、
信号日志等）见 [`../function_call/README.md`](../function_call/README.md)
与 [`../stateflow/README.md`](../stateflow/README.md) 的二次开发提示节。
