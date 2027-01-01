module Constants (option) where

#include "headers.h"
#include "local.h"

-- Without these macros, the C compiler would take the other branch.
option :: Int
#if __GLASGOW_HASKELL__ >= 900 && defined(linux_HOST_OS) + defined(darwin_HOST_OS) == 1 && MIN_VERSION_base(4, 9, 0)
option = #{const LOCAL + FROM_HEADERS + HSC_OPTION}
#else
option = 0
#endif
