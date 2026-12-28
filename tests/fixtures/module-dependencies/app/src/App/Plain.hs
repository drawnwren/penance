module App.Plain (plain) where

import Render (render)
import Render.Names (greeting)

plain :: String
plain = render greeting
