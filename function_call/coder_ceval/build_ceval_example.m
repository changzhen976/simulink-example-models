% build_ceval_example.m
% 主题：MATLAB Function 块内用 coder.ceval 调用外部 C 函数
% 文件: function_call/coder_ceval/ceval_example.slx
%
% 工作流：
%   1. 模型 Simulation Target 登记 c_gain2.c/h
%   2. MATLAB Function 块脚本内 coder.cinclude 声明头文件
%   3. y = coder.ceval('c_gain_offset2', u) 直接调用 C 函数

here = 'E:\00_ModelWorkspace\2021b\Gitea\Simulink_Wiki\function_call\coder_ceval';
mdl = 'ceval_example';
mdlFile = fullfile(here, [mdl '.slx']);
if bdIsLoaded(mdl), close_system(mdl, 0); end
if exist(mdlFile, 'file'), delete(mdlFile); end

new_system(mdl);
save_system(mdl, mdlFile);

% ============ 1. 登记 Simulation Target 自定义代码 ============
set_param(mdl, 'SimUseLocalCustomCode', 'on');
set_param(mdl, 'SimCustomHeaderCode', '#include "c_gain2.h"');
set_param(mdl, 'SimUserSources', fullfile(here, 'c_gain2.c'));
set_param(mdl, 'SimUserIncludeDirs', here);
set_param(mdl, 'SimParseCustomCode', 'on');
fprintf('自定义代码登记完成\n');

% ============ 2. MATLAB Function 块 ============
libMLF = sprintf('simulink/User-Defined\nFunctions/MATLAB Function');
add_block(libMLF, [mdl '/MLCallC']);
set_param([mdl '/MLCallC'], 'Name', 'MLCallC');
rt = sfroot;
em = rt.find('-isa', 'Stateflow.EMChart', 'Path', [mdl '/MLCallC']);
if isempty(em)
    error('MATLAB Function 块创建失败');
end
em(1).Script = sprintf([ ...
    'function y = call_c(u)\n' ...
    '%% 通过 coder.ceval 调用外部 C 函数 c_gain_offset2: y = 3*u + 0.5\n' ...
    '%%#codegen\n' ...
    'coder.cinclude(''c_gain2.h'');\n' ...
    'y = 0;  %% 输出类型/尺寸预定义（Simulink 需要显式输出类型）\n' ...
    'y = coder.ceval(''c_gain_offset2'', u);\n']);
fprintf('MATLAB Function 脚本写入完成\n');

% ============ 3. 激励与观察 ============
add_block('simulink/Sources/Ramp', [mdl '/Ramp'], 'slope', '1', 'start', '0', 'X0', '0');
add_block('simulink/Discrete/Zero-Order Hold', [mdl '/ZOH'], 'SampleTime', '0.1');
add_block('simulink/Sinks/Scope', [mdl '/Scope']);
h = add_line(mdl, 'Ramp/1', 'ZOH/1', 'autorouting', 'on');
h = add_line(mdl, 'ZOH/1', 'MLCallC/1', 'autorouting', 'on');
set_param(h, 'Name', 'u');
h = add_line(mdl, 'MLCallC/1', 'Scope/1', 'autorouting', 'on');
set_param(h, 'Name', 'y = 3u+0.5');

% ============ 4. 注释与布局 ============
ann = Simulink.Annotation([mdl '/NoteTitle']);
ann.Text = ['MATLAB Function 块用 coder.ceval 调用外部 C 函数 c_gain_offset2（c_gain2.c）：' ...
    'coder.cinclude 声明头文件，y = coder.ceval(''函数名'', 实参) 直接调用，' ...
    'C 源码同样登记在模型 Simulation Target 自定义代码里'];
ann.Position = [20 15 900 50];

set_param([mdl '/Ramp'],     'Position', [100 100 130 130]);
set_param([mdl '/ZOH'],      'Position', [190 105 230 135]);
set_param([mdl '/MLCallC'],  'Position', [330  90 430 140]);
set_param([mdl '/Scope'],    'Position', [580 100 620 140]);

set_param(mdl, 'StopTime', '1.0');
save_system(mdl);

% ============ 5. 自检 ============
close_system(mdl, 0);
load_system(mdlFile);
fprintf('重载 OK\n');
so = sim(mdl);
fprintf('仿真 OK: %s\n', class(so));
close_system(mdl, 0);
disp('BUILD_CEval DONE');
