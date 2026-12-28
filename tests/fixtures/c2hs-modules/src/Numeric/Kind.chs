module Numeric.Kind (Kind (..)) where

#include "shape.h"

{#enum kind as Kind {underscoreToCase} deriving (Eq, Show)#}
