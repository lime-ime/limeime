package org.limeime.candidate;

import android.content.Context;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.List;

/**
 * 編輯字碼, over the keys: the codes of one word in the present table. The user types a new code with the keys of this panel. It writes
 * nothing itself. CodeEditorView in PhraseEditorView.swift is the same for iOS.
 */
public final class CodeEditorView extends ScrollView {
    public interface Listener {
        /** No old code adds, and no new code removes. */
        void onChange(String old, String code);

        void onClose();
    }

    private static final int COLUMNS = 9;

    private final String word;
    private final List<String> codes;
    private final List<String[]> keys;
    private final int textColor;
    private final Listener listener;
    private final LinearLayout rows;
    private String typed = "";

    public CodeEditorView(Context context, String word, List<String> codes, List<String[]> keys, int textColor, int backgroundColor,
                          Listener listener) {
        super(context);
        this.word = word;
        this.codes = new ArrayList<>(codes);
        this.keys = keys;
        this.textColor = textColor;
        this.listener = listener;
        setPadding(dp(10), dp(8), dp(10), dp(8));
        GradientDrawable background = new GradientDrawable();
        background.setColor(backgroundColor | 0xFF000000);
        background.setCornerRadius(dp(10));
        background.setStroke(dp(1), textColor & 0x00FFFFFF | 0x40000000);
        setBackground(background);
        setClickable(true); // A touch between the buttons does not go through.
        rows = new LinearLayout(context);
        rows.setOrientation(LinearLayout.VERTICAL);
        addView(rows);
        showList();
    }

    /** The names of the code, and the keys of the user for it if they differ. 許氏 and 倚天 26 have the names only. */
    String shown(String code) {
        StringBuilder names = new StringBuilder(), caps = new StringBuilder();
        for (int i = 0; i < code.length(); i++) {
            String key = String.valueOf(code.charAt(i)), name = key, cap = key;
            for (String[] one : keys) {
                if (one[0].equals(key)) {
                    name = one[1];
                    cap = one[2];
                }
            }
            names.append(name);
            caps.append(cap);
        }
        return caps.length() == 0 || TextUtils.equals(names, caps) ? names.toString() : names + "（" + caps + "）";
    }

    private void showList() {
        rows.removeAllViews();
        row(label("編輯字碼「" + word + "」"), button("關閉", true, listener::onClose));
        for (String code : codes) {
            row(label(shown(code)), button("修改", true, () -> showTyping(code, code)), button("移除", true, () -> showQuestion(code)));
        }
        rows.addView(button("＋ 新增字碼", true, () -> showTyping(null, "")));
    }

    private void showQuestion(String code) {
        rows.removeAllViews();
        rows.addView(label("移除字碼「" + shown(code) + "」？\n「" + word + "」不再以此字碼出現。"));
        row(button("取消", true, this::showList), button("移除", true, () -> listener.onChange(code, null)));
    }

    private void showTyping(String old, String text) {
        typed = text;
        rows.removeAllViews();
        rows.addView(label(word + "　字碼：" + shown(typed)));
        boolean isNew = !typed.trim().isEmpty() && !codes.contains(typed);
        row(button("取消", true, this::showList),
                button("⌫", !typed.isEmpty(), () -> showTyping(old, typed.substring(0, typed.length() - 1))),
                button("儲存", isNew, () -> listener.onChange(old, typed)));
        for (int start = 0; start < keys.size(); start += COLUMNS) {
            LinearLayout line = new LinearLayout(getContext());
            for (int i = start; i < start + COLUMNS; i++) {
                TextView cell;
                if (i < keys.size()) {
                    String[] key = keys.get(i);
                    boolean oneLine = key[2].isEmpty() || key[2].equals(key[1]);
                    cell = button(oneLine ? key[1] : key[1] + "\n" + key[2], true, () -> showTyping(old, typed + key[0]));
                    if (!oneLine) {
                        cell.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
                        cell.setIncludeFontPadding(false);
                        cell.setPadding(0, 0, 0, 0);
                    }
                } else cell = new TextView(getContext());
                line.addView(cell, new LinearLayout.LayoutParams(0, dp(48), 1));
            }
            rows.addView(line);
        }
    }

    private void row(TextView... views) {
        LinearLayout line = new LinearLayout(getContext());
        for (TextView view : views) line.addView(view, new LinearLayout.LayoutParams(0, dp(44), 1));
        rows.addView(line);
    }

    private TextView label(String text) {
        TextView label = new TextView(getContext());
        label.setText(text);
        label.setTextSize(TypedValue.COMPLEX_UNIT_SP, 17);
        label.setTextColor(textColor);
        label.setGravity(Gravity.CENTER_VERTICAL);
        label.setPadding(dp(4), dp(4), dp(4), dp(4));
        return label;
    }

    private TextView button(String text, boolean isOn, Runnable action) {
        TextView button = label(text);
        button.setGravity(Gravity.CENTER);
        button.setMinHeight(dp(40));
        button.setEnabled(isOn);
        button.setAlpha(isOn ? 1f : 0.35f);
        button.setOnClickListener(view -> action.run());
        return button;
    }

    private int dp(int value) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, getResources().getDisplayMetrics()));
    }
}
