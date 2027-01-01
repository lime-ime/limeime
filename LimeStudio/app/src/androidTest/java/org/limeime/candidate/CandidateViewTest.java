package org.limeime.candidate;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertSame;
import static org.junit.Assert.assertTrue;

import android.graphics.Color;
import android.graphics.Paint;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.limeime.core.LimePhrases.Unit;
import org.limeime.data.Mapping;
import org.limeime.voice.DictationState;

import java.util.ArrayList;
import java.util.List;

import org.junit.Test;
import org.junit.runner.RunWith;

@RunWith(AndroidJUnit4.class)
public class CandidateViewTest {

    @Test
    public void shouldShowLimeToastWhenAnchorIsAttachedEvenIfCandidateRowIsHidden() {
        assertTrue(CandidateView.shouldShowLimeToast(true, "大易"));
    }

    @Test
    public void shouldNotShowLimeToastWithoutAttachedAnchorOrText() {
        assertFalse(CandidateView.shouldShowLimeToast(false, "大易"));
        assertFalse(CandidateView.shouldShowLimeToast(true, null));
        assertFalse(CandidateView.shouldShowLimeToast(true, ""));
    }

    @Test
    public void limeToastYAlignsWithComposingPopupHeight() {
        assertEquals(80, CandidateView.limeToastYAlignedWithComposingPopup(100, 32, 20));
        assertEquals(68, CandidateView.limeToastYAlignedWithComposingPopup(100, 32, 0));
    }

    /** The sentence of a long input is readable, and the newest keys too. */
    @Test
    public void aLongInputLeavesRoomForTheFirstCandidate() {
        Paint paint = new Paint();
        paint.setTextSize(60);
        String keys = "rupwu0wu0fu4cp3cl3", shown = CandidateView.shownKeys(keys, paint, 970);
        assertTrue(shown, shown.startsWith("…") && keys.endsWith(shown.substring(1)) && shown.length() > 4);
        assertTrue(shown, paint.measureText(shown) <= 970 / 3f && paint.measureText(shown) + paint.measureText("今天天氣很好") < 970);
        assertEquals("a short input", "su3cl3", CandidateView.shownKeys("su3cl3", paint, 970));
        assertEquals("a wide bar", keys, CandidateView.shownKeys(keys, paint, 3000));
        assertEquals("the bar has no width yet", keys, CandidateView.shownKeys(keys, paint, 0));
    }

    @Test
    public void limeToastKeepsShortTimeout() {
        assertEquals(3000, CandidateView.LIME_TOAST_TIMEOUT_MS);
    }

    @Test
    public void candidateActionButtonsStayTransparentOnThemedRow() {
        int darkCandidateBackground = Color.rgb(16, 16, 16);

        assertEquals(darkCandidateBackground,
                CandidateInInputViewContainer.actionRowBackgroundColor(darkCandidateBackground));
        assertEquals(Color.TRANSPARENT,
                CandidateInInputViewContainer.actionButtonBackgroundColor());
        assertEquals(Color.TRANSPARENT,
                CandidateInInputViewContainer.dismissButtonBackgroundColor());
    }

    @Test
    public void dictationDisplayTextReflectsStateAndPartialText() {
        assertEquals("請開始說話", CandidateView.dictationDisplayText(DictationState.LISTENING, null));
        assertEquals("這是測試", CandidateView.dictationDisplayText(DictationState.PARTIAL, "這是測試"));
        assertEquals("辨識完成中", CandidateView.dictationDisplayText(DictationState.FINALIZING, null));
        assertEquals("語音輸入錯誤", CandidateView.dictationDisplayText(DictationState.ERROR, null));
        assertEquals("", CandidateView.dictationDisplayText(DictationState.IDLE, null));
    }

    @Test
    public void dictationTextIsCenteredInCandidateWidth() {
        assertEquals(120.0f, CandidateView.dictationTextLeft(300, 60.0f), 0.001f);
        assertEquals(0.0f, CandidateView.dictationTextLeft(40, 60.0f), 0.001f);
    }

    @Test
    public void dictationErrorUsesTwoSecondCandidateStatusAndCanDismissEarly() {
        CandidateView candidateView = new CandidateView(
                InstrumentationRegistry.getInstrumentation().getTargetContext(), null);

        candidateView.showDictationErrorTemporarily();

        assertEquals(2000, CandidateView.DICTATION_ERROR_TIMEOUT_MS);
        assertTrue(candidateView.isShowingDictationStatus());
        assertTrue(candidateView.clearDictationErrorIfShowing());
        assertFalse(candidateView.isShowingDictationStatus());
        assertFalse(candidateView.clearDictationErrorIfShowing());
    }

    @Test
    public void dismissDuringDictationCancelsVoiceInsteadOfComposing() {
        CandidateView candidateView = new CandidateView(
                InstrumentationRegistry.getInstrumentation().getTargetContext(), null);
        org.limeime.LIMEService service =
                org.mockito.Mockito.mock(org.limeime.LIMEService.class);
        candidateView.setService(service);
        candidateView.showDictationStatus(DictationState.LISTENING, null);

        assertFalse(candidateView.isEmpty());
        candidateView.dismissComposingFromCandidate();

        org.mockito.Mockito.verify(service).cancelInlineDictation();
        org.mockito.Mockito.verify(service, org.mockito.Mockito.never()).dismissCandidateComposing();
    }

    @Test
    public void clampPopupYKeepsToastFromRisingAboveCandidateRowIntoHostInput() {
        // Issue #124: the reverse-lookup toast / composing popup naturally anchor at
        // (candidateTop - popupHeight), i.e. above the candidate row. In bottom-composer apps
        // (LINE/WeChat/Instagram) that area is the host message input field, so the popup must be
        // clamped down to the candidate row top (start of the IME-owned area).
        int candidateTopInWindow = 0;
        int popupHeight = 80;
        int desiredY = candidateTopInWindow - popupHeight; // -80, above the candidate row

        assertEquals(candidateTopInWindow,
                CandidateView.clampPopupYToImeArea(desiredY, candidateTopInWindow));
    }

    @Test
    public void clampPopupYLeavesNaturalPositionWhenAlreadyInsideImeArea() {
        // When the candidate row is not at the window top (e.g. floating candidate bar) and the
        // popup already sits at/below the row top, the clamp must not push it down further.
        int candidateTopInWindow = 40;
        int desiredY = 120;

        assertEquals(120, CandidateView.clampPopupYToImeArea(desiredY, candidateTopInWindow));
    }

    @Test
    public void clampPopupYAtCandidateTopIsUnchanged() {
        // Boundary: a popup already flush with the candidate row top stays put.
        assertEquals(50, CandidateView.clampPopupYToImeArea(50, 50));
    }

    @Test
    public void setSuggestionsWithoutHighlightLeavesNoSelectedCandidate() {
        CandidateView candidateView = new CandidateView(
                InstrumentationRegistry.getInstrumentation().getTargetContext(), null);
        Mapping composing = new Mapping();
        composing.setWord("salt");
        composing.setComposingCodeRecord();
        List<Mapping> suggestions = new ArrayList<>();
        suggestions.add(composing);

        candidateView.setSuggestionsWithoutHighlight(suggestions, false, "1234567890");

        assertEquals(-1, candidateView.mSelectedIndex);
    }

    /** lime-core gives 1002 results for 56j4 with the complete model. The row must not stay empty then. */
    @Test
    public void aVeryLongListIsDrawn() {
        CandidateView candidateView = new CandidateView(InstrumentationRegistry.getInstrumentation().getTargetContext(), null);
        for (int size : new int[]{499, 500, 501, 1847}) {
            List<Mapping> suggestions = new ArrayList<>();
            for (int i = 0; i < size; i++) {
                Mapping one = new Mapping();
                one.setWord("植物" + i);
                suggestions.add(one);
            }
            candidateView.setSuggestions(suggestions, false);
            assertTrue(size + " words", candidateView.computeHorizontalScrollRange() > 0);
            assertEquals(size, candidateView.mCount);
        }
    }

    @Test
    public void setSuggestionsDropsOnlyEntriesThatCannotBeDrawn() {
        CandidateView candidateView = new CandidateView(
                InstrumentationRegistry.getInstrumentation().getTargetContext(), null);
        Mapping first = new Mapping();
        first.setWord("first");
        Mapping missingWord = new Mapping();
        Mapping last = new Mapping();
        last.setWord("last");
        List<Mapping> suggestions = new ArrayList<>();
        suggestions.add(first);
        suggestions.add(null);
        suggestions.add(missingWord);
        suggestions.add(last);

        candidateView.setSuggestions(suggestions, false);

        assertEquals(2, candidateView.mSuggestions.size());
        assertSame(first, candidateView.mSuggestions.get(0));
        assertSame(last, candidateView.mSuggestions.get(1));
    }

    /** A short tap ends before the view is drawn again. It counts for the touched word, and not for the chosen one. */
    @Test
    public void aShortTapTakesTheTouchedWord() {
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            CandidateView view = new CandidateView(InstrumentationRegistry.getInstrumentation().getTargetContext(), null);
            org.limeime.LIMEService service = org.mockito.Mockito.mock(org.limeime.LIMEService.class);
            view.setService(service);
            Mapping keys = new Mapping(), learned = related("你好天", true), model = related("電信", false);
            keys.setWord("su3");
            keys.setComposingCodeRecord();
            view.setSuggestions(new ArrayList<>(java.util.Arrays.asList(keys, learned, model)), false);
            tap(view, 2);
            org.mockito.Mockito.verify(service).pickCandidateManually(2);

            view.setEditing(true, true, learned);
            view.setRemovable(learned);
            tap(view, 1);
            org.mockito.Mockito.verify(service).removeLearned(learned);
            org.mockito.Mockito.verify(service, org.mockito.Mockito.times(1)).pickCandidateManually(org.mockito.ArgumentMatchers.anyInt());
        });
    }

    private static void tap(CandidateView view, int index) {
        float x = view.mWordX[index] + view.mWordWidth[index] / 2f - view.getScrollX();
        long now = android.os.SystemClock.uptimeMillis();
        for (int action : new int[]{android.view.MotionEvent.ACTION_DOWN, android.view.MotionEvent.ACTION_UP}) {
            android.view.MotionEvent event = android.view.MotionEvent.obtain(now, now, action, x, 5, 0);
            view.onTouchEvent(event);
            event.recycle();
        }
    }

    /** Only the held candidate has the badge and removes. A tap on another one picks it. Nothing moves for reduced motion. */
    @Test
    public void theEditingModeRemovesAndNeverPicks() {
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            CandidateView view = new CandidateView(InstrumentationRegistry.getInstrumentation().getTargetContext(), null);
            org.limeime.LIMEService service = org.mockito.Mockito.mock(org.limeime.LIMEService.class);
            view.setService(service);
            Mapping keys = new Mapping(), learned = related("你好天", true), model = related("電信", false);
            keys.setWord("su3");
            keys.setComposingCodeRecord();
            List<Mapping> list = new ArrayList<>(java.util.Arrays.asList(keys, learned, model));
            view.setSuggestions(list, false);
            assertEquals("你好天", view.label(1, list));

            assertFalse("the service refuses", view.startEditing(1));
            org.mockito.Mockito.when(service.startEditing(learned)).thenReturn(true);
            assertTrue(view.startEditing(1));
            view.setEditing(true, true, learned);
            assertTrue(view.isEditing());
            org.junit.Assert.assertNull(view.label(0, list));
            assertEquals("你好天", view.label(1, list));
            assertFalse("not before the service says so", view.isBadged(learned));
            view.setRemovable(learned);
            assertTrue(view.isBadged(learned));
            assertFalse(view.isBadged(model));
            assertTrue(CandidateView.isNarrow(1080, 3f));
            assertFalse(CandidateView.isNarrow(1800, 3f));
            assertTrue(CandidateView.isMotionReduced(0f));
            assertFalse(CandidateView.isMotionReduced(1f));
            assertEquals(0, view.mWordWidth[0]);
            assertTrue(view.takeSuggstionAtIndex(1));
            assertTrue(view.takeSuggstionAtIndex(2));
            org.mockito.Mockito.verify(service).removeLearned(learned);
            org.mockito.Mockito.verify(service, org.mockito.Mockito.never()).removeLearned(model);
            org.mockito.Mockito.verify(service).pickWhileEditing(2);
            view.removeWord("你好天");
            assertEquals(2, view.mCount);

            android.widget.LinearLayout tools = view.makeEditTools();
            view.showEditTools(tools);
            assertEquals(android.view.View.VISIBLE, tools.getChildAt(0).getVisibility());
            assertEquals("編輯字碼", ((android.widget.TextView) tools.getChildAt(1)).getText().toString());
            assertEquals(android.view.View.VISIBLE, tools.getChildAt(1).getVisibility());
            view.setHasHeld(false);
            view.showEditTools(tools);
            assertEquals(android.view.View.GONE, tools.getChildAt(1).getVisibility());
            view.setEditing(false, false, null);
            assertEquals(0f, view.wobbleDegrees(), 0f);
            assertFalse(view.isEditing());
            assertEquals("su3", view.label(0, list));
            view.takeSuggstionAtIndex(1);
            org.mockito.Mockito.verify(service).pickCandidateManually(1);
        });
    }

    private static Mapping related(String word, boolean ofUser) {
        Mapping mapping = new Mapping();
        mapping.setWord(word);
        mapping.setPword("中華");
        mapping.setRelatedPhraseRecord();
        mapping.setOfUser(ofUser);
        return mapping;
    }

    /** − and ＋ change the length at the front, and a correction changes only the selected character. */
    @Test
    public void thePhraseEditorChangesTheLengthAndACharacter() {
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            List<Unit> units = new ArrayList<>();
            for (String character : new String[]{"我", "是", "陳", "曉", "明"}) units.add(new Unit("a", character));
            List<String> saved = new ArrayList<>();
            PhraseEditorView editor = new PhraseEditorView(InstrumentationRegistry.getInstrumentation().getTargetContext(), units, 4, true,
                    Color.BLACK, Color.WHITE, new PhraseEditorView.Listener() {
                @Override
                public void charactersLike(Unit unit, java.util.function.Consumer<List<Unit>> done) {
                    done.accept(java.util.Collections.singletonList(unit));
                }

                @Override
                public void onSave(List<Unit> list, String old) {
                    saved.add(list + old);
                }

                @Override
                public void onCancel() {
                }
            });
            assertEquals("[是/a, 陳/a, 曉/a, 明/a]", editor.shown().toString());
            editor.change(-1);
            assertEquals("[陳/a, 曉/a, 明/a]", editor.shown().toString());
            assertEquals("記住", editor.save.getText().toString());
            editor.select(1);
            editor.replace(new Unit("b", "小"));
            assertEquals("改成並記住", editor.save.getText().toString());
            editor.save.performClick();
            assertEquals("[[陳/a, 小/b, 明/a]陳曉明]", saved.toString());
            editor.change(1);
            assertEquals("the same character stays selected", 2, editor.selected());
            editor.change(1);
            editor.change(1);
            assertEquals("no more characters", 5, editor.shown().size());
            editor.replace(new Unit("", "龘"));
            assertFalse(editor.save.isEnabled());
            assertEquals("「龘」在目前的輸入法沒有字碼，無法記住", editor.message());
        });
    }

    @Test
    public void detachedCandidateViewDoesNotStartPopupExpansion() {
        CandidateView candidateView = new CandidateView(
                InstrumentationRegistry.getInstrumentation().getTargetContext(), null);
        org.limeime.LIMEService service =
                org.mockito.Mockito.mock(org.limeime.LIMEService.class);
        Mapping mapping = new Mapping();
        mapping.setWord("candidate");
        List<Mapping> suggestions = new ArrayList<>();
        suggestions.add(mapping);
        candidateView.setService(service);
        candidateView.setSuggestions(suggestions, false);

        candidateView.doUpdateCandidatePopup();

        assertFalse(candidateView.isCandidateExpanded());
        org.mockito.Mockito.verifyNoInteractions(service);
    }

    /** lime-core can give nearly 2,000 results, and a word can fill a whole row. */
    @Test
    public void theOpenListShowsEveryResult() {
        android.content.Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            for (String word : new String[]{"字", "一個很長的詞填滿一整列也不會有錯誤一個很長的詞填滿一整列"}) {
                CandidateView strip = new CandidateView(context, null);
                List<Mapping> all = new ArrayList<>();
                for (int i = 0; i < 2000; i++) {
                    Mapping one = new Mapping();
                    one.setWord(word);
                    all.add(one);
                }
                strip.setSuggestions(all, false);
                assertEquals(2000, strip.mCount);
                CandidateExpandedView open = new CandidateExpandedView(context, null);
                open.setParentCandidateView(strip);
                open.setSuggestions(all);
                assertEquals(word, 2000, open.shownWords());
            }
        });
    }
}
