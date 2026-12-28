module Lines (values) where

import Consumer.Data (contents)
import Consumer.Header (header)
import Consumer.Plain (plain)
import Splice (splice)

values :: [String]
values = [contents, header, plain, splice]
