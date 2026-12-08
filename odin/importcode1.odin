package main

import "core:fmt"
import "utils" // Imports the 'utils' folder relative to main.odin

main :: proc() {
    a := utils.Vec2{1, 2}
    b := utils.Vec2{3, 4}
    result := utils.add_vec2(a, b)

    fmt.println(result)
}
/src
/src/importcode1.odin main.odin
/utils is inside /src
/utils/importcode2.odin types
/utils/importcode3.odin functions

