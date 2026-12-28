module Helper (helper) where

import Other (other)

-- A splice that runs this also runs `other`, which only `helper` declares.
helper :: String
helper = "helper and " ++ other
