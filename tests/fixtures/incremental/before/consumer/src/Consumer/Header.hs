{-# LANGUAGE CPP #-}

module Consumer.Header (header) where

#include "value.h"

header :: String
header = VALUE
