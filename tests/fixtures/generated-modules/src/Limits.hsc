module Limits (limit) where

#include "limits_demo.h"

limit :: Int
limit = #{const DEMO_LIMIT}
