% build_c_caller_example.m
% 主题：C Caller 块直接调用外部 C 函数（Simulation Target 登记源码）
% 文件: function_call/c_caller/c_caller_example.slx
%
% 工作流：
%   1. 把外部 C 源码登记到模型 Simulation Target 自定义代码
%      (SimUserSources / SimCustomHeaderCode / SimUserIncludeDirs)
%   2. 放置 C Caller 块，设置 FunctionName，Simulink 解析出函数端口
%   3. 仿真时自动生成 S-function wrapper 并与 c_ext.c 一起编译

here = 'E:\00_ModelWorkspace\2021b\Gitea\Simulink_Wiki\function_call\c_caller';
mdl = 'c_caller_example';
mdlFile = fullfile(here, [mdl '.slx']);
if bdIsLoaded(mdl), close_system(mdl, 0); end
if exist(mdlFile, 'file'), delete(mdlFile); end

new_system(mdl);
save_system(mdl, mdlFile);

% ============ 1. 登记 Simulation Target 自定义代码 ============
set_param(mdl, 'SimUseLocalCustomCode', 'on');
set_param(mdl, 'SimCustomHeaderCode', '#include "c_ext.h"');
set_param(mdl, 'SimUserSources', fullfile(here, 'c_ext.c'));
set_param(mdl, 'SimUserIncludeDirs', here);
set_param(mdl, 'SimParseCustomCode', 'on');
fprintf('自定义代码登记完成\n');

% ============ 2. C Caller 块 ============
libCC = sprintf('simulink/User-Defined\nFunctions/C Caller');
add_block(libCC, [mdl '/CallC']);
set_param([mdl '/CallC'], 'FunctionName', 'c_gain_offset');
% 触发函数解析（更新图）
set_param(mdl, 'SimulationCommand', 'update');
fprintf('C Caller 函数解析完成\n');

% ============ 3. 激励与观察 ============
add_block('simulink/Sources/Ramp', [mdl '/Ramp'], 'slope', '1', 'start', '0', 'X0', '0');
add_block('simulink/Discrete/Zero-Order Hold', [mdl '/ZOH'], 'SampleTime', '0.1');
add_block('simulink/Sinks/Scope', [mdl '/Scope']);
h = add_line(mdl, 'Ramp/1', 'ZOH/1', 'autorouting', 'on');
h = add_line(mdl, 'ZOH/1', 'CallC/1', 'autorouting', 'on');
set_param(h, 'Name', 'u');
h = add_line(mdl, 'CallC/1', 'Scope/1', 'autorouting', 'on');
set_param(h, 'Name', 'y = 2.5u+1');

% ============ 4. 注释与布局 ============
ann = Simulink.Annotation([mdl '/NoteTitle']);
ann.Text = ['C Caller 块调用外部 C 函数 c_gain_offset（c_ext.c）：' ...
    '模型 Simulation Target 登记源码文件，C Caller 块声明函数名后自动解析端口，' ...
    '仿真时 Simulink 生成 S-function wrapper 并连同 c_ext.c 一起编译'];
ann.Position = [20 15 900 50];

set_param([mdl '/Ramp'], 'Position', [100 100 130 130]);
set_param([mdl '/ZOH'],  'Position', [190 105 230 135]);
set_param([mdl '/CallC'], 'Position', [330 90 430 140]);
set_param([mdl '/Scope'], 'Position', [580 100 620 140]);

set_param(mdl, 'StopTime', '1.0');
save_system(mdl);

% ============ 5. 自检 ============
close_system(mdl, 0);
load_system(mdlFile);
fprintf('重载 OK\n');
so = sim(mdl);
fprintf('仿真 OK: %s\n', class(so));
close_system(mdl, 0);
disp('BUILD_CCALLER DONE');
