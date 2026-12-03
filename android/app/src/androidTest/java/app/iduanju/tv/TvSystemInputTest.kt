package app.iduanju.tv

import androidx.compose.ui.input.key.Key
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.iduanju.ui.tv.TvActivity
import app.iduanju.tv.support.focusedTag
import app.iduanju.tv.support.press
import app.iduanju.tv.support.pressUntil
import app.iduanju.tv.support.textOf
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 电视端文字入口统一使用系统输入法，不提供遥控器逐字选择的自绘键盘。 */
@RunWith(AndroidJUnit4::class)
class TvSystemInputTest {
    @get:Rule val ui = createAndroidComposeRule<TvActivity>()

    @Test
    fun searchUsesSystemInputWithoutCustomKeyboard() {
        enterSearch()
        ui.onNodeWithTag("search:keyboard").assertDoesNotExist()
        assertEquals("search:field", ui.focusedTag())
        ui.press(Key.DirectionCenter)
        val field = ui.onNodeWithTag("search:field").assert(hasSetTextAction())
        field.performTextClearance()
        field.performTextInput(SEARCH_QUERY)
        val value = field.fetchSemanticsNode().config[SemanticsProperties.EditableText]
        assertEquals(SEARCH_QUERY, value.text)
        field.performImeAction()
        ui.waitUntil(INPUT_TIMEOUT_MS) { ui.focusedTag() == "search:field" }
        assertEquals(SEARCH_QUERY, ui.textOf("search:field"))
        ui.press(Key.DirectionCenter)
        ui.onNodeWithTag("search:field").assert(hasSetTextAction())
        ui.press(Key.Back)
        ui.waitUntil(INPUT_TIMEOUT_MS) { ui.focusedTag() == "search:field" }
        assertEquals(SEARCH_QUERY, ui.textOf("search:field"))
    }

    private fun enterSearch() {
        ui.pressUntil(Key.DirectionLeft, "进入侧栏") { it.startsWith("rail:") }
        ui.pressUntil(Key.DirectionUp, "侧栏搜索") { it == "rail:search" }
        ui.press(Key.DirectionCenter)
        ui.waitUntil(INPUT_TIMEOUT_MS) { ui.focusedTag() == "search:field" }
    }

    private companion object {
        const val SEARCH_QUERY = "系统输入法"
        const val INPUT_TIMEOUT_MS = 3_000L
    }
}
