module Numeric.AShape (corners, shapeSize) where

import Foreign.C.Types (CInt (..))

{#import Numeric.Kind#}

#include "shape.h"

{#fun pure unsafe corners {`Kind'} -> `Int'#}

shapeSize :: Int
shapeSize = {#sizeof shape#}
