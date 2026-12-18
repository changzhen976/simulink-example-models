#include "c_gain2.h"

/*
 * 外部 C 函数示例 3：y = 3.0 * u + 0.5
 * 由 MATLAB Function 块通过 coder.ceval('c_gain_offset2', u) 直接调用
 */
double c_gain_offset2(double u)
{
    return 3.0 * u + 0.5;
}
