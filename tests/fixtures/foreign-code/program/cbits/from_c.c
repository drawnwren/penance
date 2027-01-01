#include <zlib.h>
#include "Exported_stub.h"
#include "headers.h"
#include "local.h"

int from_c(void) { return exported(LOCAL) + FROM_HEADERS + C_OPTION; }

int has_zlib(void) { return zlibVersion()[0] == ZLIB_VERSION[0]; }
