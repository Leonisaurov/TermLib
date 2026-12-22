-- Slot reuse and large frames: sequential scopes, nested closures,
-- multiple results, varargs and a big constructor in one program.
local function many()
  local acc = 0
  do local a, b, c, d, e, f = 1, 1+1, 1+2, 1+3, 1+4, 1+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 2, 2+1, 2+2, 2+3, 2+4, 2+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 3, 3+1, 3+2, 3+3, 3+4, 3+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 4, 4+1, 4+2, 4+3, 4+4, 4+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 5, 5+1, 5+2, 5+3, 5+4, 5+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 6, 6+1, 6+2, 6+3, 6+4, 6+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 7, 7+1, 7+2, 7+3, 7+4, 7+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 8, 8+1, 8+2, 8+3, 8+4, 8+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 9, 9+1, 9+2, 9+3, 9+4, 9+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 10, 10+1, 10+2, 10+3, 10+4, 10+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 11, 11+1, 11+2, 11+3, 11+4, 11+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 12, 12+1, 12+2, 12+3, 12+4, 12+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 13, 13+1, 13+2, 13+3, 13+4, 13+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 14, 14+1, 14+2, 14+3, 14+4, 14+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 15, 15+1, 15+2, 15+3, 15+4, 15+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 16, 16+1, 16+2, 16+3, 16+4, 16+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 17, 17+1, 17+2, 17+3, 17+4, 17+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 18, 18+1, 18+2, 18+3, 18+4, 18+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 19, 19+1, 19+2, 19+3, 19+4, 19+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 20, 20+1, 20+2, 20+3, 20+4, 20+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 21, 21+1, 21+2, 21+3, 21+4, 21+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 22, 22+1, 22+2, 22+3, 22+4, 22+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 23, 23+1, 23+2, 23+3, 23+4, 23+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 24, 24+1, 24+2, 24+3, 24+4, 24+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 25, 25+1, 25+2, 25+3, 25+4, 25+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 26, 26+1, 26+2, 26+3, 26+4, 26+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 27, 27+1, 27+2, 27+3, 27+4, 27+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 28, 28+1, 28+2, 28+3, 28+4, 28+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 29, 29+1, 29+2, 29+3, 29+4, 29+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 30, 30+1, 30+2, 30+3, 30+4, 30+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 31, 31+1, 31+2, 31+3, 31+4, 31+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 32, 32+1, 32+2, 32+3, 32+4, 32+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 33, 33+1, 33+2, 33+3, 33+4, 33+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 34, 34+1, 34+2, 34+3, 34+4, 34+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 35, 35+1, 35+2, 35+3, 35+4, 35+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 36, 36+1, 36+2, 36+3, 36+4, 36+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 37, 37+1, 37+2, 37+3, 37+4, 37+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 38, 38+1, 38+2, 38+3, 38+4, 38+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 39, 39+1, 39+2, 39+3, 39+4, 39+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 40, 40+1, 40+2, 40+3, 40+4, 40+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 41, 41+1, 41+2, 41+3, 41+4, 41+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 42, 42+1, 42+2, 42+3, 42+4, 42+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 43, 43+1, 43+2, 43+3, 43+4, 43+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 44, 44+1, 44+2, 44+3, 44+4, 44+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 45, 45+1, 45+2, 45+3, 45+4, 45+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 46, 46+1, 46+2, 46+3, 46+4, 46+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 47, 47+1, 47+2, 47+3, 47+4, 47+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 48, 48+1, 48+2, 48+3, 48+4, 48+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 49, 49+1, 49+2, 49+3, 49+4, 49+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 50, 50+1, 50+2, 50+3, 50+4, 50+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 51, 51+1, 51+2, 51+3, 51+4, 51+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 52, 52+1, 52+2, 52+3, 52+4, 52+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 53, 53+1, 53+2, 53+3, 53+4, 53+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 54, 54+1, 54+2, 54+3, 54+4, 54+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 55, 55+1, 55+2, 55+3, 55+4, 55+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 56, 56+1, 56+2, 56+3, 56+4, 56+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 57, 57+1, 57+2, 57+3, 57+4, 57+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 58, 58+1, 58+2, 58+3, 58+4, 58+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 59, 59+1, 59+2, 59+3, 59+4, 59+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 60, 60+1, 60+2, 60+3, 60+4, 60+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 61, 61+1, 61+2, 61+3, 61+4, 61+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 62, 62+1, 62+2, 62+3, 62+4, 62+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 63, 63+1, 63+2, 63+3, 63+4, 63+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 64, 64+1, 64+2, 64+3, 64+4, 64+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 65, 65+1, 65+2, 65+3, 65+4, 65+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 66, 66+1, 66+2, 66+3, 66+4, 66+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 67, 67+1, 67+2, 67+3, 67+4, 67+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 68, 68+1, 68+2, 68+3, 68+4, 68+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 69, 69+1, 69+2, 69+3, 69+4, 69+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 70, 70+1, 70+2, 70+3, 70+4, 70+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 71, 71+1, 71+2, 71+3, 71+4, 71+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 72, 72+1, 72+2, 72+3, 72+4, 72+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 73, 73+1, 73+2, 73+3, 73+4, 73+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 74, 74+1, 74+2, 74+3, 74+4, 74+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 75, 75+1, 75+2, 75+3, 75+4, 75+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 76, 76+1, 76+2, 76+3, 76+4, 76+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 77, 77+1, 77+2, 77+3, 77+4, 77+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 78, 78+1, 78+2, 78+3, 78+4, 78+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 79, 79+1, 79+2, 79+3, 79+4, 79+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 80, 80+1, 80+2, 80+3, 80+4, 80+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 81, 81+1, 81+2, 81+3, 81+4, 81+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 82, 82+1, 82+2, 82+3, 82+4, 82+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 83, 83+1, 83+2, 83+3, 83+4, 83+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 84, 84+1, 84+2, 84+3, 84+4, 84+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 85, 85+1, 85+2, 85+3, 85+4, 85+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 86, 86+1, 86+2, 86+3, 86+4, 86+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 87, 87+1, 87+2, 87+3, 87+4, 87+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 88, 88+1, 88+2, 88+3, 88+4, 88+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 89, 89+1, 89+2, 89+3, 89+4, 89+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 90, 90+1, 90+2, 90+3, 90+4, 90+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 91, 91+1, 91+2, 91+3, 91+4, 91+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 92, 92+1, 92+2, 92+3, 92+4, 92+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 93, 93+1, 93+2, 93+3, 93+4, 93+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 94, 94+1, 94+2, 94+3, 94+4, 94+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 95, 95+1, 95+2, 95+3, 95+4, 95+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 96, 96+1, 96+2, 96+3, 96+4, 96+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 97, 97+1, 97+2, 97+3, 97+4, 97+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 98, 98+1, 98+2, 98+3, 98+4, 98+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 99, 99+1, 99+2, 99+3, 99+4, 99+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 100, 100+1, 100+2, 100+3, 100+4, 100+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 101, 101+1, 101+2, 101+3, 101+4, 101+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 102, 102+1, 102+2, 102+3, 102+4, 102+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 103, 103+1, 103+2, 103+3, 103+4, 103+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 104, 104+1, 104+2, 104+3, 104+4, 104+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 105, 105+1, 105+2, 105+3, 105+4, 105+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 106, 106+1, 106+2, 106+3, 106+4, 106+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 107, 107+1, 107+2, 107+3, 107+4, 107+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 108, 108+1, 108+2, 108+3, 108+4, 108+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 109, 109+1, 109+2, 109+3, 109+4, 109+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 110, 110+1, 110+2, 110+3, 110+4, 110+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 111, 111+1, 111+2, 111+3, 111+4, 111+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 112, 112+1, 112+2, 112+3, 112+4, 112+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 113, 113+1, 113+2, 113+3, 113+4, 113+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 114, 114+1, 114+2, 114+3, 114+4, 114+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 115, 115+1, 115+2, 115+3, 115+4, 115+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 116, 116+1, 116+2, 116+3, 116+4, 116+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 117, 117+1, 117+2, 117+3, 117+4, 117+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 118, 118+1, 118+2, 118+3, 118+4, 118+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 119, 119+1, 119+2, 119+3, 119+4, 119+5; acc = acc + a + f end
  do local a, b, c, d, e, f = 120, 120+1, 120+2, 120+3, 120+4, 120+5; acc = acc + a + f end
  return acc
end
print(many())

-- closures capturing reused slots keep their own cells
local fs = {}
for i = 1, 40 do
  local x = i * 2
  local y = x + 1
  fs[i] = function() return x, y end
end
local sum = 0
for i = 1, 40 do local a, b = fs[i](); sum = sum + a + b end
print(sum)

-- multiple results and varargs in tight scopes
local function pack3(...) return select('#', ...), ... end
local function consume(...)
  local n, a, b, c = pack3(...)
  do local x, y = pack3(n, a) ; return x, y, b, c end
end
print(consume(7, 8, 9))

-- a large constructor
local big = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143, 144, 145, 146, 147, 148, 149, 150, 151, 152, 153, 154, 155, 156, 157, 158, 159, 160, 161, 162, 163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 173, 174, 175, 176, 177, 178, 179, 180, 181, 182, 183, 184, 185, 186, 187, 188, 189, 190, 191, 192, 193, 194, 195, 196, 197, 198, 199, 200, 201, 202, 203, 204, 205, 206, 207, 208, 209, 210, 211, 212, 213, 214, 215, 216, 217, 218, 219, 220, 221, 222, 223, 224, 225, 226, 227, 228, 229, 230, 231, 232, 233, 234, 235, 236, 237, 238, 239, 240, 241, 242, 243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 253, 254, 255, 256, 257, 258, 259, 260, 261, 262, 263, 264, 265, 266, 267, 268, 269, 270, 271, 272, 273, 274, 275, 276, 277, 278, 279, 280, 281, 282, 283, 284, 285, 286, 287, 288, 289, 290, 291, 292, 293, 294, 295, 296, 297, 298, 299, 300, 301, 302, 303, 304, 305, 306, 307, 308, 309, 310, 311, 312, 313, 314, 315, 316, 317, 318, 319, 320, 321, 322, 323, 324, 325, 326, 327, 328, 329, 330, 331, 332, 333, 334, 335, 336, 337, 338, 339, 340, 341, 342, 343, 344, 345, 346, 347, 348, 349, 350, 351, 352, 353, 354, 355, 356, 357, 358, 359, 360, 361, 362, 363, 364, 365, 366, 367, 368, 369, 370, 371, 372, 373, 374, 375, 376, 377, 378, 379, 380, 381, 382, 383, 384, 385, 386, 387, 388, 389, 390, 391, 392, 393, 394, 395, 396, 397, 398, 399, 400, 401, 402, 403, 404, 405, 406, 407, 408, 409, 410, 411, 412, 413, 414, 415, 416, 417, 418, 419, 420, 421, 422, 423, 424, 425, 426, 427, 428, 429, 430, 431, 432, 433, 434, 435, 436, 437, 438, 439, 440, 441, 442, 443, 444, 445, 446, 447, 448, 449, 450, 451, 452, 453, 454, 455, 456, 457, 458, 459, 460, 461, 462, 463, 464, 465, 466, 467, 468, 469, 470, 471, 472, 473, 474, 475, 476, 477, 478, 479, 480, 481, 482, 483, 484, 485, 486, 487, 488, 489, 490, 491, 492, 493, 494, 495, 496, 497, 498, 499, 500}
print(#big, big[1] + big[500])

-- complex nested expressions
local function expr(a, b, c, d, e)
  return (((a + b) * (c - d)) ^ 2) % (e + 1) + -((a - b) // (c + 1)) * (~e & 0xF)
end
print(expr(11, 7, 5, 3, 2))
