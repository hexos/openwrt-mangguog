/** Linux 7.x compatibility shims for the aic8800 out-of-tree driver.
 *
 *  aic8800 是闭源风格的外置驱动，跑在两个较新的内核 API 变更上会失败：
 *   - in_irq()       在 Linux 6.14 被删除（等价于 in_hardirq()）；
 *   - strncpy()      在 Linux 7.x 被删除，驱动里 20 多处调用因此变成
 *                    未定义符号，modpost 阶段报
 *                       ERROR: modpost: aic8800_fdrv.ko: symbol 'strncpy' undefined!
 *
 *  这个头文件由包 Makefile 用 -include 传给每个编译单元，提供等价实现：
 *  aic8800_kstrncpy() 保持 glibc strncpy() 的语义（最多拷贝 count 字节，
 *  不足则补 '\0'，源串过长时不写结尾 '\0'），因此调用点只改函数名即可，
 *  行为与旧内核完全一致。
 */
#ifndef AIC8800_COMPAT_LINUX_7X_H
#define AIC8800_COMPAT_LINUX_7X_H

#include <linux/types.h>
#include <linux/version.h>
#include <linux/preempt.h>

#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 14, 0)
#ifndef in_irq
#define in_irq() in_hardirq()
#endif
#endif

#if LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0)
static inline char *aic8800_kstrncpy(char *dest, const char *src, size_t count)
{
	size_t i;

	for (i = 0; i < count && src[i] != '\0'; i++)
		dest[i] = src[i];
	for (; i < count; i++)
		dest[i] = '\0';

	return dest;
}
#endif

#endif /* AIC8800_COMPAT_LINUX_7X_H */
