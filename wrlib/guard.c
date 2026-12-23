/* libpng and libjpeg leave with longjmp() when something is wrong. This is in C
 * because Zig cannot call setjmp(), which may return twice.
 *
 * Returns 0 if run() was left that way. Nothing that run() would do at its end is
 * done then, such as releasing memory: that is up to the caller. */

#include <setjmp.h>

int r_guard(jmp_buf *jump, void (*run)(void *), void *data)
{
	if (setjmp(*jump))
		return 0;
	run(data);
	return 1;
}
