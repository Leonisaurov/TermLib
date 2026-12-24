-- termlib.ansi (real module): escape sequences are pure strings.
local ansi = require("termlib.ansi")
print(("%q"):format(ansi.move(3, 4)))
print(("%q"):format(ansi.up()), ("%q"):format(ansi.down(2)))
print(("%q"):format(ansi.right(5)), ("%q"):format(ansi.left(5)))
print(("%q"):format(ansi.next_line(2)), ("%q"):format(ansi.prev_line(3)))
print(("%q"):format(ansi.column(7)), ("%q"):format(ansi.save()), ("%q"):format(ansi.restore()))
print(("%q"):format(ansi.home()), ("%q"):format(ansi.csi("1;31", "m")))
print(#ansi.ESC, ansi.ESC:byte())
