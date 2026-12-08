package utils

// Notice we can use Vec2 directly because it's in the same package (folder)
add_vec2 :: proc(a, b: Vec2) -> Vec2 {
    return Vec2{a.x + b.x, a.y + b.y}
}
