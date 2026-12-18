% build_legacy_code_example.m
% 主题：Legacy Code Tool 把存量 C 函数封装成 S-Function 块
% 文件: function_call/legacy_code/legacy_code_example.slx
%
% 工作流：
%   1. legacy_code('initialize') 得到 spec 结构
%   2. 指定函数原型 / 源文件 / 头文件 / S-Function 名
%   3. sfcn_cmex_generate 生成 C MEX wrapper（sfun_c_lpf.c）
%   4. compile 编译成 sfun_c_lpf.mexw64
%   5. slblock_generate 把封装好的块加进模型

here = 'E:\00_ModelWorkspace\2021b\Gitea\Simulink_Wiki\function_call\legacy_code';
mdl = 'legacy_code_example';
mdlFile = fullfile(here, [mdl '.slx']);
if bdIsLoaded(mdl), close_system(mdl, 0); end
if exist(mdlFile, 'file'), delete(mdlFile); end

% 清理上次生成的产物（保留手写的 c_lpf.c/h）
if exist(fullfile(here, 'sfun_c_lpf.c'), 'file')
    delete(fullfile(here, 'sfun_c_lpf.c'));
end
if exist(fullfile(here, 'sfun_c_lpf.mexw64'), 'file')
    delete(fullfile(here, 'sfun_c_lpf.mexw64'));
end

new_system(mdl);
save_system(mdl, mdlFile);

% ============ 1. LCT spec ============
def = legacy_code('initialize');
def.SFunctionName = 'sfun_c_lpf';
def.SourceFiles   = {'c_lpf.c'};
def.HeaderFiles   = {'c_lpf.h'};
def.IncPaths      = {here};
def.SrcPaths      = {here};
% 函数原型: y1 = c_lpf(u1)
def.OutputFcnSpec = 'double y1 = c_lpf(double u1)';
fprintf('LCT spec 就绪\n');

% ============ 2. 生成 + 编译（产物落在模型文件夹） ============
cd(here);   % LCT 在当前目录生成 wrapper 与 mex
legacy_code('sfcn_cmex_generate', def);
fprintf('wrapper 生成完成\n');
legacy_code('compile', def);
fprintf('mex 编译完成\n');

% ============ 3. 把块加进模型 ============
load_system(mdlFile);
legacy_code('slblock_generate', def, mdl);
fprintf('S-Function 块已加入模型\n');
% 找到新加的块并重命名
blks = find_system(mdl, 'SearchDepth', 1, 'Type', 'Block');
for i = 1:numel(blks)
    nm = strrep(blks{i}, newline, ' ');
    if contains(nm, 'sfun_c_lpf') || strcmp(get_param(blks{i}, 'BlockType'), 'S-Function')
        set_param(blks{i}, 'Name', 'CLPF');
        fprintf('块改名: %s -> CLPF\n', nm);
        break;
    end
end

% ============ 4. 激励与观察 ============
add_block('simulink/Sources/Pulse Generator', [mdl '/Pulse'], ...
    'Period', '0.4', 'PulseWidth', '50', 'Amplitude', '1');
add_block('simulink/Discrete/Zero-Order Hold', [mdl '/ZOH'], 'SampleTime', '0.02');
h = add_line(mdl, 'Pulse/1', 'ZOH/1', 'autorouting', 'on');
h = add_line(mdl, 'ZOH/1', 'CLPF/1', 'autorouting', 'on');
set_param(h, 'Name', 'u');
add_block('simulink/Sinks/Scope', [mdl '/Scope']);
set_param([mdl '/Scope'], 'NumInputPorts', '2');
h = add_line(mdl, 'ZOH/1', 'Scope/1', 'autorouting', 'on');   % 分支
set_param(h, 'Name', 'u');
h = add_line(mdl, 'CLPF/1', 'Scope/2', 'autorouting', 'on');
set_param(h, 'Name', 'yLPF');

% ============ 5. 注释与布局 ============
ann = Simulink.Annotation([mdl '/NoteTitle']);
ann.Text = ['Legacy Code Tool 封装存量 C 函数 c_lpf（一阶低通，状态存于 C 静态变量）：' ...
    'sfcn_cmex_generate 生成 sfun_c_lpf.c wrapper，compile 编译为 mex，' ...
    'slblock_generate 生成带 mask 的 S-Function 块。脉冲经低通后边沿变缓'];
ann.Position = [20 15 900 50];

set_param([mdl '/Pulse'], 'Position', [ 60 100  95 130]);
set_param([mdl '/ZOH'],   'Position', [160 105 200 135]);
set_param([mdl '/CLPF'],  'Position', [320  90 430 140]);
set_param([mdl '/Scope'], 'Position', [560 100 600 150]);

set_param(mdl, 'StopTime', '2.0');
save_system(mdl);

% ============ 6. 自检 ============
close_system(mdl, 0);
load_system(mdlFile);
fprintf('重载 OK\n');
so = sim(mdl);
fprintf('仿真 OK: %s\n', class(so));
close_system(mdl, 0);
disp('BUILD_LCT DONE');
