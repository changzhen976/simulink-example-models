#include "c_ext.h"

/*
 * 外部 C 函数示例 1：被 C Caller 块直接调用的存量 C 函数
 * y = 2.5 * u + 1.0
 */
double c_gain_offset(double u)
{
    return 2.5 * u + 1.0;
}
