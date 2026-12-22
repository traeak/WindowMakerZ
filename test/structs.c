/* What the C compiler thinks of the shared structs; see structs.zig. */
#include <stddef.h>
#include "structs.h"

const size_t wm_test_sizes[4] = {
	sizeof(WWindow), offsetof(WWindow, flags),
	sizeof(WScreen), offsetof(WScreen, flags),
};
