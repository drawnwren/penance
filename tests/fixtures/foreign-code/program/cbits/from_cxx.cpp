#include "headers.h"
#include "local.h"

template <typename T> T add(T left, T right) { return left + right; }

extern "C" int from_cxx(void) { return add(LOCAL, FROM_HEADERS) + CXX_OPTION; }
