#include "c_lpf.h"

/*
 * 外部 C 函数示例 2：被 Legacy Code Tool 封装成 S-Function 的一阶低通滤波器
 *   y += alpha * (u - y)
 * 滤波器状态 y 保存在函数的静态变量里，演示"存量 C 代码带内部状态"的封装。
 */
#define LPF_ALPHA 0.15

double c_lpf(double u)
{
    static double y = 0.0;
    y += LPF_ALPHA * (u - y);
    return y;
}
