package com.uzukip.gokapi.desktop.platform

import java.awt.Component
import java.awt.KeyboardFocusManager
import java.awt.MouseInfo
import java.awt.Window
import java.awt.event.MouseEvent
import javax.swing.SwingUtilities

/**
 * Ends the mouse press that started a drag out of the window. Swing's drag export swallows the
 * button release, and Compose only clears a button on a release, so it would keep the button
 * down: the dragged row stays pressed, every row the pointer crosses looks pressed, and the next
 * click only finishes the old press. [release] sends the missing release, far out of bounds so
 * it can't land on anything, then a move to where the pointer is so hover picks up again. The
 * row's click handler already gave up the press when the drag took the pointer's movement.
 */
internal class DragPress private constructor(private val component: Component) {
    fun release() = SwingUtilities.invokeLater {
        dispatch(MouseEvent.MOUSE_RELEASED, Far, Far, 0, MouseEvent.BUTTON1)
        val pointer = MouseInfo.getPointerInfo()?.location ?: return@invokeLater
        SwingUtilities.convertPointFromScreen(pointer, component)
        val id = if (component.isShowing && component.contains(pointer)) MouseEvent.MOUSE_MOVED else MouseEvent.MOUSE_EXITED
        dispatch(id, pointer.x, pointer.y, 0, MouseEvent.NOBUTTON)
    }

    private fun dispatch(id: Int, x: Int, y: Int, modifiers: Int, button: Int) =
        component.dispatchEvent(MouseEvent(component, id, System.currentTimeMillis(), modifiers, x, y, 0, false, button))

    companion object {
        private const val Far = -100_000

        /** The component under the pointer as a drag starts: the one Compose took the press on. */
        fun capture(): DragPress? {
            val pointer = MouseInfo.getPointerInfo()?.location ?: return null
            val window = KeyboardFocusManager.getCurrentKeyboardFocusManager().activeWindow?.takeIf { it.bounds.contains(pointer) }
                ?: Window.getWindows().firstOrNull { it.isShowing && it.bounds.contains(pointer) }
                ?: return null
            SwingUtilities.convertPointFromScreen(pointer, window)
            return SwingUtilities.getDeepestComponentAt(window, pointer.x, pointer.y)?.let(::DragPress)
        }
    }
}
