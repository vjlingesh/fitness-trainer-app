package com.fitnesstrainer.droid.ui.theme

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Shapes
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * Space. Six steps, used everywhere, so gaps are chosen from a set rather than typed.
 */
object Space {
    val xs: Dp = 4.dp
    val sm: Dp = 8.dp
    val md: Dp = 12.dp
    val lg: Dp = 16.dp
    val xl: Dp = 24.dp
    val xxl: Dp = 32.dp
}

object Shape {
    /** The panel corner, matching the iOS `Theme.corner`. */
    val corner: Dp = 14.dp

    /** The one card a screen is allowed. */
    val panel = RoundedCornerShape(corner)

    /** Segmented controls, buttons. */
    val control = RoundedCornerShape(10.dp)

    /** The tick box. Square-ish, because a checkmark in a circle is every other app. */
    val tick = RoundedCornerShape(4.dp)

    /**
     * What `MaterialTheme` is handed, so stock components round the same way the app's own
     * ones do. M3 Expressive's shape family is larger than M3's was; these stay conservative
     * because the screens are dense with data and a fat corner eats the row.
     */
    val material = Shapes(
        extraSmall = RoundedCornerShape(4.dp),
        small = RoundedCornerShape(8.dp),
        medium = RoundedCornerShape(corner),
        large = RoundedCornerShape(20.dp),
        extraLarge = RoundedCornerShape(28.dp),
    )
}
