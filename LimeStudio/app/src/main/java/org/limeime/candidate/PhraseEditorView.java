/*
 *
 *  *
 *  **    Copyright 2026, The LimeIME Open Source Project
 *  **
 *  **    Project Url: http://github.com/lime-ime/limeime/
 *  **
 *  **    This program is free software: you can redistribute it and/or modify
 *  **    it under the terms of the GNU General Public License as published by
 *  **    the Free Software Foundation, either version 3 of the License, or
 *  **    (at your option) any later version.
 *  *
 *  **    This program is distributed in the hope that it will be useful,
 *  **    but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  **    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  **    GNU General Public License for more details.
 *  *
 *  **    You should have received a copy of the GNU General Public License
 *  **    along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *  *
 *
 */

package org.limeime.candidate;

import android.content.Context;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.limeime.core.LimePhrases;
import org.limeime.core.LimePhrases.Unit;

import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;

/**
 * 記住新詞, over the keys: the characters of the phrase, − and ＋ for its length, and the other characters with the same keys for a
 * correction. It writes nothing itself. PhraseEditorView.swift has the same for iOS.
 */
public final class PhraseEditorView extends LinearLayout {
    public static final int MIN_LENGTH = 2, MAX_LENGTH = 8;

    public interface Listener {
        /** Gives the characters with the same keys, in the main thread and maybe later. */
        void charactersLike(Unit unit, Consumer<List<Unit>> done);

        /** @param old the characters of the text before the change */
        void onSave(List<Unit> units, String old);

        void onCancel();
    }

    private final List<Unit> all, units;
    private final boolean isCommitted;
    private final Listener listener;
    private final int textColor;
    private final LinearLayout phrase, others;
    private final TextView shorter, longer, message;
    final TextView save;
    private int count;
    /** The user corrects this character of {@link #shown}. */
    private int selected = 0;

    /**
     * @param units       the last characters that the user typed, the newest one last
     * @param count       so many of them are in the phrase at the start
     * @param isCommitted the text is already in the application, so a correction changes it there too
     */
    public PhraseEditorView(Context context, List<Unit> units, int count, boolean isCommitted, int textColor, int backgroundColor, Listener listener) {
        super(context);
        all = new ArrayList<>(units);
        this.units = new ArrayList<>(units);
        this.count = Math.min(Math.max(count, MIN_LENGTH), Math.min(units.size(), MAX_LENGTH));
        this.isCommitted = isCommitted;
        this.listener = listener;
        this.textColor = textColor;
        setOrientation(VERTICAL);
        setPadding(dp(12), dp(8), dp(12), dp(8));
        GradientDrawable background = new GradientDrawable();
        background.setColor(backgroundColor | 0xFF000000);
        background.setCornerRadius(dp(10));
        background.setStroke(dp(1), textColor & 0x00FFFFFF | 0x40000000);
        setBackground(background);
        setClickable(true); // A touch between the buttons does not go through.

        phrase = new LinearLayout(context);
        others = new LinearLayout(context);
        shorter = button("−", 26, () -> change(-1));
        shorter.setContentDescription("減少一字");
        longer = button("＋", 26, () -> change(1));
        longer.setContentDescription("增加一字");
        LinearLayout top = new LinearLayout(context);
        top.addView(scrolling(phrase), new LayoutParams(0, dp(48), 1));
        top.addView(shorter, new LayoutParams(dp(48), dp(48)));
        top.addView(longer, new LayoutParams(dp(48), dp(48)));
        addView(top);
        addView(scrolling(others), new LayoutParams(LayoutParams.MATCH_PARENT, dp(48)));

        message = new TextView(context);
        message.setTextSize(14);
        message.setTextColor(textColor);
        message.setPadding(0, dp(4), 0, dp(4));
        addView(message);

        save = button("記住", 18, () -> this.listener.onSave(shown(), text(all)));
        save.setTypeface(Typeface.DEFAULT_BOLD);
        LinearLayout bottom = new LinearLayout(context);
        bottom.addView(button("取消", 18, listener::onCancel), new LayoutParams(0, dp(48), 1));
        bottom.addView(save, new LayoutParams(0, dp(48), 1));
        addView(bottom);
        update();
    }

    List<Unit> shown() {
        return new ArrayList<>(units.subList(units.size() - count, units.size()));
    }

    int selected() {
        return selected;
    }

    String message() {
        return message.getVisibility() == VISIBLE ? message.getText().toString() : null;
    }

    /** − removes characters from the front, and ＋ adds older ones. */
    void change(int step) {
        int next = count + step;
        if (next < MIN_LENGTH || next > MAX_LENGTH || next > units.size()) return;
        count = next;
        selected = Math.min(Math.max(selected + step, 0), next - 1);
        update();
    }

    void select(int place) {
        if (place < 0 || place >= count) return;
        selected = place;
        update();
    }

    /** The user corrects the selected character. */
    void replace(Unit unit) {
        units.set(units.size() - count + selected, unit);
        update();
    }

    /** The last {@link #count} characters */
    private String text(List<Unit> list) {
        StringBuilder text = new StringBuilder();
        for (Unit unit : list.subList(list.size() - count, list.size())) text.append(unit.character);
        return text.toString();
    }

    private void update() {
        List<Unit> shown = shown();
        phrase.removeAllViews();
        for (int i = 0; i < shown.size(); i++) {
            int place = i;
            phrase.addView(character(shown.get(i), i == selected, () -> select(place)));
        }
        enable(shorter, count > MIN_LENGTH);
        enable(longer, count < Math.min(units.size(), MAX_LENGTH));
        save.setText(isCommitted && !text(units).equals(text(all)) ? "改成並記住" : "記住");
        String missing = null;
        for (Unit unit : shown) if (missing == null && unit.key.isEmpty() && LimePhrases.hasChinese(unit.character)) missing = unit.character;
        enable(save, missing == null);
        message.setText(missing == null ? "" : "「" + missing + "」在目前的輸入法沒有字碼，無法記住");
        message.setVisibility(missing == null ? GONE : VISIBLE);

        others.removeAllViews();
        Unit wanted = shown.get(selected);
        listener.charactersLike(wanted, list -> {
            if (!shown().get(selected).equals(wanted)) return;
            others.removeAllViews();
            for (Unit unit : list) others.addView(character(unit, unit.equals(wanted), () -> replace(unit)));
        });
    }

    private TextView character(Unit unit, boolean isOn, Runnable action) {
        TextView button = button(unit.character, 24, action);
        button.setMinWidth(dp(40));
        button.setPadding(dp(6), 0, dp(6), 0);
        button.setSelected(isOn);
        if (isOn) {
            GradientDrawable background = new GradientDrawable();
            background.setColor(textColor & 0x00FFFFFF | 0x28000000);
            background.setCornerRadius(dp(6));
            button.setBackground(background);
        }
        button.setLayoutParams(new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT));
        return button;
    }

    private TextView button(String text, int size, Runnable action) {
        TextView button = new TextView(getContext());
        button.setText(text);
        button.setTextSize(size);
        button.setTextColor(textColor);
        button.setGravity(Gravity.CENTER);
        button.setSingleLine(true);
        button.setOnClickListener(view -> action.run());
        return button;
    }

    private static void enable(View button, boolean isOn) {
        button.setEnabled(isOn);
        button.setAlpha(isOn ? 1 : 0.35f);
    }

    private HorizontalScrollView scrolling(LinearLayout row) {
        HorizontalScrollView scroll = new HorizontalScrollView(getContext());
        scroll.setHorizontalScrollBarEnabled(false);
        scroll.addView(row, new HorizontalScrollView.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT));
        return scroll;
    }

    private int dp(int size) {
        return Math.round(size * getResources().getDisplayMetrics().density);
    }
}
