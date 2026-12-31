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
import android.content.res.Resources;
import android.content.res.TypedArray;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Point;
import android.graphics.PorterDuff;
import android.graphics.Rect;
import android.graphics.PixelFormat;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.os.Message;
import android.os.SystemClock;
import android.provider.Settings;
import androidx.annotation.NonNull;
import androidx.core.content.ContextCompat;
import android.util.AttributeSet;
import android.text.TextPaint;
import android.text.TextUtils;
import android.util.Log;
import android.util.TypedValue;
import android.view.Display;
import android.view.GestureDetector;
import android.view.Gravity;
import android.view.LayoutInflater;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewGroup.LayoutParams;
import android.view.ViewParent;
import android.view.WindowManager;
import android.widget.ImageButton;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.PopupWindow;
import android.widget.ScrollView;
import android.widget.TextView;

import org.limeime.LIMEService;
import org.limeime.R;
import org.limeime.core.LimePhrases;
import org.limeime.data.Mapping;
import org.limeime.global.LIME;
import org.limeime.global.LIMEPreferenceManager;
import org.limeime.limedb.LimeDB;
import org.limeime.voice.DictationState;

import java.lang.ref.WeakReference;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedList;
import java.util.List;
import java.util.Objects;


public class CandidateView extends View implements View.OnClickListener {

    private static final boolean DEBUG = false;
    private static final String TAG = "CandidateView";
    static final int LIME_TOAST_TIMEOUT_MS = 3000;
    static final int DICTATION_ERROR_TIMEOUT_MS = 2000;

    protected static final int OUT_OF_BOUNDS = -1;

    protected LIMEService mService;
    protected List<Mapping> mSuggestions;
    protected CandidateView mCandidateView;
    private TextView embeddedComposing;

    protected int mSelectedIndex;
    protected int mTouchX = OUT_OF_BOUNDS;

    //private boolean mTypedWordValid;
    private boolean mShowNumber; //Jeremy '11,5,25 for showing physical keyboard number or not.

    protected Rect mBgPadding;


    /** A list up to this length gets more as soon as the user scrolls or opens it. A longer one waits until the user is near its end. */
    private static final int FIRST_LIST = 100;
    private static final int SCROLL_PIXELS = 20;

    // Add by Jeremy '10, 3, 29.
    // Suggestions size
    protected int mCount = 0;
    //Composing view
    private TextView mComposingTextView;
    private TextView mComposingPopupTextView;
    private static PopupWindow mComposingTextPopup;

    //private String mComposingText = "";

    protected int[] mWordWidth = new int[FIRST_LIST];
    protected int[] mWordX = new int[FIRST_LIST];

    protected static int X_GAP = 12;

    private static final List<Mapping> EMPTY_LIST = new LinkedList<>();


    protected int mHeight;
    protected int configHeight;
    private int currentX;

    protected int mColorBackground;
    protected int mColorNormalText;
    protected int mColorDismissPill;
    protected int mColorNormalTextHighlight;
    protected int mColorInvertedTextTransparent;

    protected int mColorComposingText;
    protected int mColorComposingBackground;


    protected int mColorComposingCodeHighlight;
    protected int mColorComposingCode;

    protected int mColorSpacer;

    protected Drawable mDrawableSuggestHighlight;
    protected Drawable mDrawableVoiceInput;
    protected Drawable mDrawableEmojiInput;
    protected Drawable mDrawableExpandDownButton;
    protected Drawable mDrawableExpandUpButton;
    protected Drawable mDrawableCloseButton;
    protected Drawable mDrawableKeyboardShow;

    protected int mColorSelKey;
    protected int mColorSelKeyShifted;
    
    protected int mVerticalPadding;
    protected int mExpandButtonWidth;

    protected Paint mCandidatePaint;
    protected Paint mSelKeyPaint;



    private boolean mScrolled;
    protected int mTargetScrollX;
    private String mDisplaySelkey = "1234567890";

    protected int mTotalWidth;

    private boolean goLeft = false;
    private boolean goRight = false;
    private boolean hasSlide = false;
    //private int bgcolor = 0;

    private View mCandidatePopupContainer;
    private PopupWindow mCandidatePopupWindow;

    protected int mScreenWidth;
    protected int mScreenHeight;

    protected GestureDetector mGestureDetector;
    protected final Context mContext;

    protected LIMEPreferenceManager mLIMEPref;

    private CandidateExpandedView mPopupCandidateView;
    private ScrollView mPopupScrollView;
    private boolean candidateExpanded = false;
    private PopupWindow mLimeToastPopup;
    private TextView mLimeToastTextView;
    private int mPopupDismissButtonWidth;

    private boolean waitingForMoreRecords = false;

    private boolean mTransparentCandidateView = false;
    private DictationState mDictationState = DictationState.IDLE;
    private String mDictationText = "";

    //private Rect padding = null;

    /**
     * Construct a CandidateView for showing suggested words for completion.
     */

    public CandidateView(Context context, AttributeSet attrs) {
        this(context, attrs, R.attr.LIMECandidateView);
    }
    @SuppressWarnings("deprecation")
    public CandidateView(Context context, AttributeSet attrs, int defStyle) {

        super(context, attrs, defStyle);

        mContext = context;

        mCandidateView = this;
        embeddedComposing = null;  // Jeremy '15,6,4 for embedded composing view in candidateView when floating candidateView (not fixed)

        mLIMEPref = new LIMEPreferenceManager(context);

        //Jeremy '16,7,24 get themed objects
        mColorDismissPill = ContextCompat.getColor(context, R.color.keyboard_background_light);
        try (TypedArray a = context.getTheme().obtainStyledAttributes(
                attrs, R.styleable.LIMECandidateView, defStyle, R.style.LIMECandidateView)) {

            int n = a.getIndexCount();

            for (int i = 0; i < n; i++) {
                int attr = a.getIndex(i);

                if (attr == R.styleable.LIMECandidateView_suggestHighlight) {
                        mDrawableSuggestHighlight = a.getDrawable(attr);
                } else if (attr == R.styleable.LIMECandidateView_voiceInputIcon) {
                        mDrawableVoiceInput = a.getDrawable(attr);
                } else if (attr == R.styleable.LIMECandidateView_emojiButtonIcon) {
                        mDrawableEmojiInput = a.getDrawable(attr);
                } else if (attr == R.styleable.LIMECandidateView_ExpandDownButtonIcon) {
                        mDrawableExpandDownButton = a.getDrawable(attr);
                } else if (attr == R.styleable.LIMECandidateView_ExpandUpButtonIcon) {
                        mDrawableExpandUpButton = a.getDrawable(attr);
                } else if (attr == R.styleable.LIMECandidateView_closeButtonIcon) {
                        mDrawableCloseButton = a.getDrawable(attr);
                } else if (attr == R.styleable.LIMECandidateView_keyboardShowIcon) {
                        mDrawableKeyboardShow = a.getDrawable(attr);
                } else if (attr == R.styleable.LIMECandidateView_candidateBackground) {
                        mColorBackground = a.getColor(attr,  ContextCompat.getColor(context, R.color.third_background_light));
                } else if (attr == R.styleable.LIMECandidateView_composingTextColor) {
                        mColorComposingText = a.getColor(attr,  ContextCompat.getColor(context, R.color.second_foreground_light));
                } else if (attr == R.styleable.LIMECandidateView_composingBackgroundColor) {
                        mColorComposingBackground = a.getColor(attr,  ContextCompat.getColor(context, R.color.composing_background_light));
                } else if (attr == R.styleable.LIMECandidateView_candidateNormalTextColor) {
                        mColorNormalText = a.getColor(attr,  ContextCompat.getColor(context, R.color.foreground_light));
                } else if (attr == R.styleable.LIMECandidateView_candidateNormalTextHighlightColor) {
                        mColorNormalTextHighlight = a.getColor(attr,  ContextCompat.getColor(context, R.color.foreground_light));
                } else if (attr == R.styleable.LIMECandidateView_composingCodeColor) {
                        mColorComposingCode = a.getColor(attr,  ContextCompat.getColor(context, R.color.color_common_green_hl));
                } else if (attr == R.styleable.LIMECandidateView_composingCodeHighlightColor) {
                        mColorComposingCodeHighlight = a.getColor(attr,  ContextCompat.getColor(context, R.color.third_background_light));
                } else if (attr == R.styleable.LIMECandidateView_spacerColor) {
                        mColorSpacer = a.getColor(attr,  ContextCompat.getColor(context, R.color.candidate_spacer));
                } else if (attr == R.styleable.LIMECandidateView_selKeyColor) {
                        mColorSelKey = a.getColor(attr,  ContextCompat.getColor(context, R.color.candidate_selection_keys));
                } else if (attr == R.styleable.LIMECandidateView_selKeyShiftedColor) {
                        mColorSelKeyShifted = a.getColor(attr,  ContextCompat.getColor(context, R.color.color_common_green_hl));
                } else if (attr == R.styleable.LIMECandidateView_dismissPillColor) {
                        mColorDismissPill = a.getColor(attr,  ContextCompat.getColor(context, R.color.keyboard_background_light));
                }
            }
        }

       final Resources r = context.getResources();
        WindowManager wm = (WindowManager) context.getSystemService(Context.WINDOW_SERVICE);

        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
            // API 30+ approach
            android.view.WindowMetrics metrics = wm.getCurrentWindowMetrics();
            mScreenWidth = metrics.getBounds().width();
            mScreenHeight = metrics.getBounds().height();
        } else {
            // API < 30 approach - use deprecated APIs with proper suppression
            // Both getDefaultDisplay() and getSize() are deprecated but necessary for API < 30
            @SuppressWarnings("deprecation")
            Display display = wm.getDefaultDisplay();
            Point screenSize = new Point();
            display.getSize(screenSize);
            mScreenWidth = screenSize.x;
            mScreenHeight = screenSize.y;
        }

        mVerticalPadding = (int) (r.getDimensionPixelSize(R.dimen.candidate_vertical_padding) * mLIMEPref.getFontSize());
        configHeight = (int) (r.getDimensionPixelSize(R.dimen.candidate_stripe_height) * mLIMEPref.getFontSize());
        mHeight = configHeight + mVerticalPadding;
        mExpandButtonWidth = r.getDimensionPixelSize(R.dimen.candidate_expand_button_width);// *mLIMEPref.getFontSize());

        mCandidatePaint = new Paint();
        mCandidatePaint.setColor(mColorNormalText);
        mCandidatePaint.setAntiAlias(true);
        mCandidatePaint.setTextSize(r.getDimensionPixelSize(R.dimen.candidate_font_size) * mLIMEPref.getFontSize());
        mCandidatePaint.setStrokeWidth(0);


        mSelKeyPaint = new Paint();
        mSelKeyPaint.setColor(mColorSelKey);
        mSelKeyPaint.setAntiAlias(true);
        mSelKeyPaint.setTextSize(r.getDimensionPixelSize(R.dimen.candidate_number_font_size) * mLIMEPref.getFontSize());
        mSelKeyPaint.setStyle(Paint.Style.FILL_AND_STROKE);


        //final SharedPreferences sp = PreferenceManager.getDefaultSharedPreferences(context);
        //Jeremy '12,4,23 add mContext parameter.  The constructor without context is deprecated
        mGestureDetector = new GestureDetector(mContext, new GestureDetector.SimpleOnGestureListener() {
            @Override
            public void onLongPress(@NonNull MotionEvent e) {
                if (mEditing || mScrolled || isShowingDictationStatus()) return;
                mHeld = startEditing(indexAt((int) e.getX() + getScrollX()));
            }

            @Override
            public boolean onScroll(MotionEvent e1, MotionEvent e2,
                                    float distanceX, float distanceY) {

                if (DEBUG)
                    Log.i(TAG, "onScroll(): distanceX = " + distanceX + "; distanceY = " + distanceY);


                //Jeremy '12,4,8 filter out small scroll which is actually candidate selection.
                if (Math.abs(distanceX) < (float) mHeight / 5 && Math.abs(distanceY) < (float) mHeight / 5)
                    return true;

                mScrolled = true;

                // Update full candidate list before scroll
                checkHasMoreRecords();


                int sx = getScrollX();
                sx += (int) distanceX;
                if (sx < 0) {
                    sx = 0;
                }
                if (sx + getWidth() > mTotalWidth) {
                    sx -= (int) distanceX;
                }

                if (mLIMEPref.getSelectDefaultOnSliding()) {
                    hasSlide = true;
                    mTargetScrollX = sx;
                    scrollTo(sx, getScrollY());
                    currentX = getScrollX(); //Jeremy '12,7,6 set currentX to the left edge of current scrollview after scrolled
                } else {
                    hasSlide = false;
                    if (distanceX < 0) {
                        goLeft = true;
                        goRight = false;
                    } else if (distanceX > 0) {
                        goLeft = false;
                        goRight = true;
                    } else {
                        mTargetScrollX = sx;
                    }
                }

                return true;
            }
        }, new Handler(Looper.getMainLooper()));

    }

    public void applyFollowSystemAccentColor(int accentColor, boolean darkTheme) {
        if ((accentColor >>> 24) == 0) return;

        mDrawableSuggestHighlight = createFollowSystemSuggestHighlight(accentColor, darkTheme);
        mColorComposingCode = accentColor;
        mColorSelKeyShifted = accentColor;
        mColorNormalTextHighlight = darkTheme ? 0xFFFFFFFF : 0xFF000000;
        mColorComposingCodeHighlight = mColorNormalTextHighlight;
        invalidate();
    }

    private Drawable createFollowSystemSuggestHighlight(int accentColor, boolean darkTheme) {
        final float density = getResources().getDisplayMetrics().density;
        GradientDrawable drawable = new GradientDrawable();
        drawable.setShape(GradientDrawable.RECTANGLE);
        drawable.setCornerRadius(4f * density);
        drawable.setColor(withAlpha(accentColor, darkTheme ? 0x66 : 0x44));
        return drawable;
    }

    private static int withAlpha(int color, int alpha) {
        return (color & 0x00FFFFFF) | ((alpha & 0xFF) << 24);
    }

    /*
    * New embedded composing view inside candidate container for floating candidate mode. Jeremy '15,6,14
    * (android 5.1 does not allow popup composing go over candidate area).
     */
    public void setEmbeddedComposingView(TextView composingView) {
        if (DEBUG)
            Log.i(TAG, "setEmbeddedComposingView()");
        embeddedComposing = composingView;
    }

    private final UIHandler mHandler = new UIHandler(this);

    private static class UIHandler extends Handler {

        private final WeakReference<CandidateView> mCandidateViewWeakReference;


        private static final int MSG_UPDATE_UI = 1;
        private static final int MSG_UPDATE_COMPOSING = 2;
        private static final int MSG_HIDE_COMPOSING = 3;
        private static final int MSG_SHOW_CANDIDATE_POPUP = 4;
        private static final int MSG_HIDE_CANDIDATE_POPUP = 5;
        private static final int MSG_SET_COMPOSING = 6;
        private static final int MSG_SHOW_LIME_TOAST = 7;
        private static final int MSG_HIDE_LIME_TOAST = 8;
        private static final int MSG_CLEAR_DICTATION_ERROR = 9;

        public UIHandler(CandidateView candiInstance) {
            super(Looper.getMainLooper());
            mCandidateViewWeakReference = new WeakReference<>(candiInstance);
        }

        @Override
        public void handleMessage(Message msg) {
            if (DEBUG) Log.i(TAG, "UIHandler.handleMessage(): message:" + msg.what);

            CandidateView mCandiInstance = mCandidateViewWeakReference.get();
            if (mCandiInstance == null) return;

            switch (msg.what) {
                case MSG_UPDATE_UI:
                    mCandiInstance.doUpdateUI();
                    break;
                case MSG_UPDATE_COMPOSING:
                    mCandiInstance.doUpdateComposing();
                    break;
                case MSG_HIDE_COMPOSING: {
                    mCandiInstance.doHideComposing();
                    break;
                }
                case MSG_SHOW_CANDIDATE_POPUP: {
                    mCandiInstance.doUpdateCandidatePopup();
                    break;
                }
                case MSG_HIDE_CANDIDATE_POPUP: {
                    mCandiInstance.doHideCandidatePopup();
                    break;
                }
                case MSG_SET_COMPOSING: {
                    String composingText = (String) msg.obj;
                    if (DEBUG)
                        Log.i(TAG, "UIHandler.handleMessage(): composingText" + composingText);
                    mCandiInstance.doSetComposing(composingText);
                    break;
                }
                case MSG_SHOW_LIME_TOAST: {
                    CharSequence text = (CharSequence) msg.obj;
                    mCandiInstance.doShowLimeToast(text);
                    break;
                }
                case MSG_HIDE_LIME_TOAST: {
                    mCandiInstance.doHideLimeToast();
                    break;
                }
                case MSG_CLEAR_DICTATION_ERROR: {
                    mCandiInstance.clearDictationErrorIfShowing();
                    break;
                }
            }
        }

        public void updateUI(int delay) {

            sendMessageDelayed(obtainMessage(MSG_UPDATE_UI, 0, 0, null), delay);

        }

        public void setComposing(String text, int delay) {
            sendMessageDelayed(obtainMessage(MSG_SET_COMPOSING, 0, 0, text), delay);
        }

        public void updateComposing(int delay) {
            sendMessageDelayed(obtainMessage(MSG_UPDATE_COMPOSING, 0, 0, null), delay);
        }

        public void dismissComposing(int delay) {
            sendMessageDelayed(obtainMessage(MSG_HIDE_COMPOSING, 0, 0, null), delay);
        }

        public void showCandidatePopup(int delay) {
            sendMessageDelayed(obtainMessage(MSG_SHOW_CANDIDATE_POPUP, 0, 0, null), delay);
        }

        public void dismissCandidatePopup(int delay) {
            sendMessageDelayed(obtainMessage(MSG_HIDE_CANDIDATE_POPUP, 0, 0, null), delay);
        }

        public void cancelCandidatePopupShow() {
            removeMessages(MSG_SHOW_CANDIDATE_POPUP);
        }

        public void showLimeToast(CharSequence text) {
            removeMessages(MSG_SHOW_LIME_TOAST);
            removeMessages(MSG_HIDE_LIME_TOAST);
            sendMessage(obtainMessage(MSG_SHOW_LIME_TOAST, 0, 0, text));
            sendMessageDelayed(obtainMessage(MSG_HIDE_LIME_TOAST, 0, 0, null), LIME_TOAST_TIMEOUT_MS);
        }

        public void showLimeToastUntilNextKey(CharSequence text) {
            removeMessages(MSG_SHOW_LIME_TOAST);
            removeMessages(MSG_HIDE_LIME_TOAST);
            sendMessage(obtainMessage(MSG_SHOW_LIME_TOAST, 0, 0, text));
        }

        public void hideLimeToast() {
            removeMessages(MSG_SHOW_LIME_TOAST);
            removeMessages(MSG_HIDE_LIME_TOAST);
            sendMessage(obtainMessage(MSG_HIDE_LIME_TOAST, 0, 0, null));
        }

        public void scheduleDictationErrorTimeout() {
            removeMessages(MSG_CLEAR_DICTATION_ERROR);
            sendEmptyMessageDelayed(MSG_CLEAR_DICTATION_ERROR, DICTATION_ERROR_TIMEOUT_MS);
        }

        public void cancelDictationErrorTimeout() {
            removeMessages(MSG_CLEAR_DICTATION_ERROR);
        }

        // Issue #124: synchronously drop composing (cancel its pending delayed show/hide and
        // hide it now) so the reverse-lookup toast never races a still-visible composing popup.
        public void forceHideComposing() {
            removeMessages(MSG_UPDATE_COMPOSING);
            removeMessages(MSG_HIDE_COMPOSING);
            CandidateView candiInstance = mCandidateViewWeakReference.get();
            if (candiInstance != null) candiInstance.doHideComposing();
        }

    }


    public void doUpdateUI() {

        if (DEBUG)
            Log.i(TAG, "doUpdateUI()");

        if ((mSuggestions == null || mSuggestions.isEmpty())
                && (mCandidatePopupWindow != null && mCandidatePopupWindow.isShowing())) {
            doHideCandidatePopup();
            return;
        }


        if (mCandidatePopupWindow != null && mCandidatePopupWindow.isShowing()) {
            doUpdateCandidatePopup();
        } else {
            if (!waitingForMoreRecords) {  // New suggestion list, reset scroll to (0,0);
                scrollTo(0, 0);
                mTargetScrollX = 0;
            }
            resetWidth();  // update layout width of this view
            invalidate();  // caused onDraw and update mTotoalX

        }
        waitingForMoreRecords = false;

    }

    protected void updateFontSize() {
        Resources r = mContext.getResources();
        float scaling = mLIMEPref.getFontSize();
        mVerticalPadding = (int) (r.getDimensionPixelSize(R.dimen.candidate_vertical_padding) * scaling);
        mCandidatePaint.setTextSize(r.getDimensionPixelSize(R.dimen.candidate_font_size) * scaling);
        mSelKeyPaint.setTextSize(r.getDimensionPixelSize(R.dimen.candidate_number_font_size) * scaling);
        configHeight = (int) (r.getDimensionPixelSize(R.dimen.candidate_stripe_height) * scaling);
        if (DEBUG)
            Log.i(TAG, "updateFontSize(), scaling=" + scaling + ", mVerticalPadding=" + mVerticalPadding);
    }

    private void doHideCandidatePopup() {
        if (DEBUG)
            Log.i(TAG, "doHideCandidatePopup()");

        if (mCandidatePopupWindow != null && mCandidatePopupWindow.isShowing()) {
            mCandidatePopupWindow.dismiss();
            //resetWidth();
        }
        candidateExpanded = false;

        doUpdateUI();
        
        // Update CandidateView width constraint when popup is closed
        if (mService != null) {
            mService.updateCandidateViewWidthConstraint();
        }
    }

    /*
    * Contains requestLayout() which can only call from UI thread
    */
    private void resetWidth() {
        if (mEditing && getWidth() > 0 && mHeight > 0) { // The container gives the width.
            if (getLayoutParams().height != mHeight) getLayoutParams().height = mHeight;
            requestLayout();
            return;
        }
        if (DEBUG)
            Log.i(TAG, "resetWidth() mHeight:" + mHeight);
        int candiWidth = mScreenWidth;
        if (!isEmpty())
            candiWidth -= mContext.getResources().getDimensionPixelSize(R.dimen.candidate_dismiss_button_width);
        if (mTotalWidth > mScreenWidth || isEmpty()) candiWidth -= mExpandButtonWidth;
        if (DEBUG)
            Log.i(TAG, "resetWidth() candiWidth:" + candiWidth);
        this.setLayoutParams(new LinearLayout.LayoutParams(candiWidth, mHeight));
        requestLayout();
    }


    public void doUpdateCandidatePopup() {
        if (DEBUG)
            Log.i(TAG, "doUpdateCandidatePopup(), mHeight:" + mHeight);

        if (!isAttachedToWindow() || getWindowToken() == null) {
            candidateExpanded = false;
            return;
        }

        //Jeremy '11,8.27 do vibrate and sound on candidateview expand button pressed.
        if (!candidateExpanded)
            mService.doVibrateSound(0);

        candidateExpanded = true;
        dismissEditToolsRow();
        requestLayout();
        doHideComposing();

        checkHasMoreRecords();

        if (mCandidatePopupWindow == null) {

            mCandidatePopupWindow = new PopupWindow(mContext);
            // Allow popup to extend beyond window bounds when expanding upward
            mCandidatePopupWindow.setClippingEnabled(false);
            mCandidatePopupWindow.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.LOLLIPOP) {
                mCandidatePopupWindow.setElevation(0f);
            }
            LayoutInflater inflater = (LayoutInflater) mContext.getSystemService(
                    Context.LAYOUT_INFLATER_SERVICE);
            mCandidatePopupContainer = inflater.inflate(R.layout.candidatepopup, (ViewGroup) this.getRootView(), false);

            mCandidatePopupContainer.setBackgroundColor(mColorBackground);

            mCandidatePopupWindow.setContentView(mCandidatePopupContainer);

            ImageButton popupDismiss = mCandidatePopupContainer.findViewById(R.id.candidate_dismiss);
            if (popupDismiss != null) {
                popupDismiss.setOnClickListener(this);
                popupDismiss.setPadding(0, 0, 0, 0);
                popupDismiss.setScaleType(ImageButton.ScaleType.CENTER);
                popupDismiss.setMinimumWidth(0);
                popupDismiss.setMinimumHeight(0);
                popupDismiss.setImageDrawable(makeDismissButtonGlyph());
                popupDismiss.setBackground(makeDismissButtonBackground());
                popupDismiss.measure(MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
                        MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED));
                storePopupDismissButtonWidth(popupDismiss);
            }

            ImageButton popupCollapse = mCandidatePopupContainer.findViewById(R.id.candidate_expand_collapse);
            if (popupCollapse != null) {
                popupCollapse.setOnClickListener(new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        hideCandidatePopup();
                    }
                });
                popupCollapse.setPadding(0, 0, 0, 0);
                popupCollapse.setScaleType(ImageButton.ScaleType.CENTER);
                popupCollapse.setMinimumWidth(0);
                popupCollapse.setMinimumHeight(0);
                popupCollapse.setBackgroundColor(Color.TRANSPARENT);
            }

            mPopupScrollView = mCandidatePopupContainer.findViewById(R.id.sv);
            mPopupScrollView.setOnScrollChangeListener((view, x, y, oldX, oldY) -> {
                if (y > oldY) checkHasMoreRecords();
            });

            CandidateExpandedView popupCandidate =
                    mCandidatePopupContainer.findViewById(R.id.candidatePopup);
            popupCandidate.setParentCandidateView(this);
            popupCandidate.setParentScrollView(mPopupScrollView);
            popupCandidate.setService(mService);

            mPopupCandidateView = popupCandidate;


        }

        if (mSuggestions.isEmpty()) return;


        mCandidatePopupWindow.setContentView(mCandidatePopupContainer);
        int[] offsetOnScreen = new int[2];
        this.getLocationOnScreen(offsetOnScreen);
        
        // Determine expansion direction based on keyboard visibility
        boolean expandUpward = (mService != null) && mService.isKeyboardViewHidden();
        ImageButton popupCollapse = mCandidatePopupContainer.findViewById(R.id.candidate_expand_collapse);
        if (popupCollapse != null) {
            popupCollapse.setImageDrawable(expandUpward ? mDrawableExpandDownButton : mDrawableExpandUpButton);
        }
        int candidateViewHeight = getHeight();
        configurePopupOverlayControls(candidateViewHeight);
        configurePopupEditTools(candidateViewHeight);
        int availableSpaceAbove = offsetOnScreen[1];
        int availableSpaceBelow = mScreenHeight - offsetOnScreen[1] - candidateViewHeight;

        int myHeight = getHeight();
        mPopupCandidateView.setSuggestions(mSuggestions);
        // SPLIT_ONE_HAND_KB: match the anchored key block (one-hand / numpad anchor) —
        // insets come from the rendered keyboard, like the candidate strip's padding.
        // The expanded view wraps rows to the popup width (it cannot read the anchor
        // insets itself from inside the popup hierarchy).
        final int anchorLeft = anchorInsetLeft();
        final int popWidth = keyboardWidth() - anchorLeft - anchorInsetRight();
        mPopupCandidateView.setContentWidth(popWidth);
        mPopupCandidateView.prepareLayout();

        mPopupCandidateView.measure(MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
                MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED));

        int popHeight;
        int popupContentHeight;
        if (expandUpward) {
            // Physical keyboard path: the soft keyboard is hidden and only the candidate bar remains.
            popupContentHeight = popupHeight(availableSpaceAbove, mPopupCandidateView.getMeasuredHeight(), true);
            popHeight = hiddenKeyboardPopupWindowHeight(popupContentHeight, mScreenHeight - offsetOnScreen[1]);
        } else {
            // Soft keyboard visible: cover the live candidate bar and keyboard view with one coherent popup.
            popHeight = popupHeight(visibleKeyboardPopupHeight(availableSpaceBelow, candidateViewHeight),
                    mPopupCandidateView.getMeasuredHeight(), false);
            popupContentHeight = popHeight;
        }
        mCandidatePopupContainer.setBackgroundColor(mColorBackground);
        mPopupScrollView.setBackgroundColor(mColorBackground);

        if (DEBUG)
            Log.i(TAG, "doUpdateCandidatePopup(), expandUpward=" + expandUpward
                            + ", mHeight=" + mHeight
                            + ", getHeight() = " + getHeight()
                            + ", mPopupCandidateView.getHeight() = " + mPopupCandidateView.getHeight()
                            + ", mPopupScrollView.getHeight() = " + mPopupScrollView.getHeight()
                            + ", offsetOnScreen[1] = " + offsetOnScreen[1]
                            + ", availableSpaceAbove = " + availableSpaceAbove
                            + ", availableSpaceBelow = " + availableSpaceBelow
                            + ", popHeight = " + popHeight
                            + ", popupContentHeight = " + popupContentHeight
                            + ", CandidateExpandedView.measureHeight = " + mPopupCandidateView.getMeasuredHeight()
            );


        if (mCandidatePopupWindow.isShowing()) {
            if (DEBUG)
                Log.i(TAG, "doUpdateCandidatePopup(),mCandidatePopup.isShowing ");
            mCandidatePopupWindow.update(anchorLeft, 0, popWidth, popHeight);
        } else {
            mCandidatePopupWindow.setWidth(popWidth);
            mCandidatePopupWindow.setHeight(popHeight);
            // Bottom-positioned popup covers the live candidate bar and soft keyboard. When the
            // soft keyboard is hidden, the opaque bottom area covers the original candidate strip
            // so expanded candidates do not duplicate it.
            mCandidatePopupWindow.showAtLocation(getRootView(), Gravity.BOTTOM | Gravity.START, anchorLeft, 0);
            mPopupScrollView.scrollTo(0, 0);
        }

        //Jeremy '12,5,31 do update layoutparams after popupWindow update or creation.
        int scrollContentHeight = expandUpward ? popHeight : popupContentHeight;
        mPopupCandidateView.setLayoutParams(
                new ScrollView.LayoutParams(ScrollView.LayoutParams.MATCH_PARENT
                        , scrollContentHeight));

        mPopupScrollView.setLayoutParams(
                popupFrameContentLayoutParams(scrollContentHeight));
        mPopupScrollView.setPadding(0, 0, 0, (expandUpward ? 0 : navigationBarHeight())
                + (mEditing && hasNarrowScreen() ? candidateViewHeight : 0));


    }

    /** The container of the candidate bar and the keys. It stands beside or above the navigation bar. */
    private View keyboardContainer() {
        for (ViewParent parent = getParent(); parent != null; parent = parent.getParent()) {
            if (parent instanceof CandidateInInputViewContainer) return (View) parent;
        }
        return null;
    }

    /**
     * The height that the keyboard keeps free for the navigation bar, 0 before Android 15.
     * The popup covers this place too, so the end of its list must stop above it.
     */
    private int navigationBarHeight() {
        View container = keyboardContainer();
        return container == null ? 0 : container.getPaddingBottom();
    }

    /** The width of the keyboard. In landscape it is less than the display when the navigation bar is at the side. */
    private int keyboardWidth() {
        View container = keyboardContainer();
        return container == null || container.getWidth() == 0 ? mScreenWidth : container.getWidth();
    }

    // SPLIT_ONE_HAND_KB: horizontal insets of the anchored key block, read from the
    // rendered keyboard (0 when full width) — keeps the expanded popup aligned with
    // the strip and key block in one-hand / numpad-anchored modes.
    protected int anchorInsetLeft() {
        org.limeime.keyboard.LIMEBaseKeyboard kb = renderedKeyboard();
        return kb == null ? 0 : kb.getAnchorLeftInset();
    }

    protected int anchorInsetRight() {
        org.limeime.keyboard.LIMEBaseKeyboard kb = renderedKeyboard();
        return kb == null ? 0 : kb.getAnchorRightInset();
    }

    private org.limeime.keyboard.LIMEBaseKeyboard renderedKeyboard() {
        View kbView = getRootView().findViewById(R.id.keyboard);
        if (kbView instanceof org.limeime.keyboard.LIMEKeyboardBaseView)
            return ((org.limeime.keyboard.LIMEKeyboardBaseView) kbView).getKeyboard();
        return null;
    }

    public void setComposingText(String composingText) {
        if (DEBUG)
            Log.i(TAG, "setComposingText():composingText:" + composingText);
        if (!composingText.trim().isEmpty()) {
            mHandler.setComposing(composingText, 0);
            showComposing();
        } else {
            hideComposing();
        }


    }

    public void doHideComposing() {

        if (DEBUG)
            Log.i(TAG, "doHideComposing()");

        if (mComposingTextView == null) return;

        if (embeddedComposing != null || // for embedded composing in floating candidateView
                (mComposingTextPopup != null  // for fixed candidate View
                        && (mComposingTextPopup.isShowing()) || mComposingTextView.getVisibility() == VISIBLE)) {

            mComposingTextView.setVisibility(INVISIBLE);
            if (embeddedComposing == null && mComposingTextPopup != null && mComposingTextPopup.isShowing()) {
                mComposingTextPopup.dismiss();
            }
        }
    }

    /**
     * Jeremy '12,6,2 separated from doupdateComposing
     */

    public void doSetComposing(String composingText) {
        if (DEBUG)
            Log.i(TAG, "doSetComposing():" + composingText + "; this.isShown()" + this.isShown() +
                    "(mComposingTextView == null):" + (mComposingTextView == null) +
                    ";(embeddedComposing == null):" + (embeddedComposing != null));

        // Initialize mComposingTextView as embedding composing or popup window for fixed candidate mode. Jeremy '15,6,4

        if (embeddedComposing != null) {
            if( mComposingTextView != embeddedComposing ) {
                mComposingTextView = embeddedComposing;
                mComposingTextView.setBackgroundColor(mColorComposingBackground);
                mComposingTextView.setTextColor(mColorComposingText);
            }

        } else {
            if (mComposingPopupTextView == null) {
                LayoutInflater inflater
                        = (LayoutInflater) mContext.getSystemService(Context.LAYOUT_INFLATER_SERVICE);
                mComposingPopupTextView = (TextView) inflater.inflate(R.layout.composingtext, (ViewGroup) getRootView(), false);

                if (mComposingTextPopup == null) {
                    mComposingTextPopup = new PopupWindow(mContext);
                    mComposingTextPopup.setTouchable(false);
                }
                //mComposingTextPopup.setWindowLayoutMode(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT);  //Deprecated in API 23. Jeremy '16,7,16
                mComposingTextPopup.setWidth(LayoutParams.WRAP_CONTENT);
                mComposingTextPopup.setHeight(LayoutParams.WRAP_CONTENT);
                mComposingTextPopup.setContentView(mComposingPopupTextView);
                mComposingTextPopup.setBackgroundDrawable(null);
            }
            if (mComposingTextView != mComposingPopupTextView) {
                mComposingTextView = mComposingPopupTextView;
                mComposingTextView.setBackgroundColor(mColorComposingBackground);
                mComposingTextView.setTextColor(mColorComposingText);

            }
        }


        if (composingText != null) {
            mComposingTextView.setText(composingText);
            //The text size got is converted into PX already. Thus force setup the setTextSize in unit of PX.
            float scaledTextSize =
                    mContext.getResources().getDimensionPixelSize(R.dimen.composing_text_size) * mLIMEPref.getFontSize();
            mComposingTextView.setTextSize(TypedValue.COMPLEX_UNIT_PX, scaledTextSize);

        } else
            return;

        mComposingTextView.invalidate();  //Jeremy '12,6,2 invalidate and measure so as to get correct height and width later. 
        mComposingTextView.setVisibility(VISIBLE);
        if (candidateExpanded) {
            mComposingTextView.setVisibility(INVISIBLE);
            if (mComposingTextPopup != null && mComposingTextPopup.isShowing()) {
                mComposingTextPopup.dismiss();
            }
            return;
        }

        //Jeremy '15,6, 4 bypass updating popup when composing view is embedded in candidate container

        if (embeddedComposing == null)
            doUpdateComposing();

    }

    /**
     * Update composing to correct location with a delay after setComposing.
     */

    public void doUpdateComposing() {
        if (DEBUG)
            Log.i(TAG, "doUpdateComposing(): this.isShown()" + this.isShown() +
                    "; embeddedComposing is null:" + (embeddedComposing == null));

        if (!shouldShowComposingPopup(candidateExpanded, this.isShown())) {
            doHideComposing();
            return;
        }

        if (embeddedComposing != null)
            return; //Jeremy '15,6, 4 bypass updating popup when composing view is embedded in candidate container

        //mComposingTextView.measure(
                //MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
                //MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED));
        //final int popupWidth = mComposingTextView.getMeasuredWidth();  //Jeremy '12,6,2 use getWidth and getHeight instead
        //final int popupHeight = mComposingTextView.getMeasuredHeight();
        // getMeasuredWidth cannot get correct width of textVIEW in android 6 Jeremy '16,7,16
        String composingText =  String.valueOf(mComposingTextView.getText());
        //if(composingText == null) return;  // avoid measureText on null object.  Jeremy '16/7/26

        Paint paint = mComposingTextView.getPaint();
        Paint.FontMetrics metrics = paint.getFontMetrics();
        final int popupHeight = (int)(metrics.bottom - metrics.top);


        int[] offsetInWindow = new int[2];
        this.getLocationInWindow(offsetInWindow);
        int mPopupComposingY = offsetInWindow[1];
        int mPopupComposingX = popupBaseXInWindow(offsetInWindow[0]);
        // A line that is too long loses its start (android:ellipsize), so the user sees the newest keys.
        final int popupWidth = Math.min((int) Math.ceil(paint.measureText(composingText)),
                Math.max(1, getRootView().getWidth() - mPopupComposingX));

        mPopupComposingY -= popupHeight;


        if (DEBUG)
            Log.i(TAG, "doUpdateComposing():mPopupComposingX:" + mPopupComposingX
                    + ". mPopupComposingY:" + mPopupComposingY
                    + ". popupWidth = " + popupWidth
                    + ". popupHeight = " + popupHeight
                    + ". mComposingTextPopup.isShowing()=" + mComposingTextPopup.isShowing());


        try {
            if (mComposingTextPopup.isShowing()) {
                mComposingTextPopup.update(mPopupComposingX, mPopupComposingY,
                        popupWidth, popupHeight);
            } else {
                mComposingTextPopup.setWidth(popupWidth);
                mComposingTextPopup.setHeight(popupHeight);
                mComposingTextPopup.showAtLocation(this, Gravity.NO_GRAVITY, mPopupComposingX,
                        mPopupComposingY);
            }
        }catch(Exception e){
            // ignore candidate construct error
            Log.e(TAG, "Error in candidate view", e);
        }

    }

    public void showComposing() {
        if (DEBUG)
            Log.i(TAG, "showComposing()");
        //jeremy '12,6,3 moved the creation of mComposingTextPopup and mComposingTextView from doUpdateComposing
        //Jeremy '12,4,8 to avoid fc when hard keyboard is engaged and candidateview is not shown
        if (!shouldShowComposingPopup(candidateExpanded, this.isShown())) return;

        final int composingShowDelayMs = 50; // Delay before showing composing text
        mHandler.updateComposing(composingShowDelayMs);

    }

    public void hideComposing() {
        if (DEBUG)
            Log.i(TAG, "hideComposing()");
        final int composingDismissDelayMs = 100; // Delay before dismissing composing text
        mHandler.dismissComposing(composingDismissDelayMs); //Jeremy '12,6,3 the same delay as showComposing to avoid showed after hided

    }

    public void showCandidatePopup() {
        if (DEBUG)
            Log.i(TAG, "showCandidatePopup()");

        mHandler.showCandidatePopup(0);


    }

    public void hideCandidatePopup() {
        if (DEBUG)
            Log.i(TAG, "hideCandidatePopup()");

        mHandler.dismissCandidatePopup(0);

    }

    public void dismissComposingFromCandidate() {
        hideCandidatePopup();
        if (mService != null) {
            if (isShowingDictationStatus()) {
                mService.cancelInlineDictation();
            } else {
                mService.dismissCandidateComposing();
            }
        } else {
            clear();
        }
    }

    public Drawable makeDismissButtonBackground() {
        GradientDrawable background = new GradientDrawable();
        // feat#N01: iOS-path pill — tint with the themed keyboard-background colour (per theme,
        // analogous to iOS normalKey) at ~38% so the dismiss button reads as a soft, translucent key.
        int keyRgb = mColorDismissPill & 0x00ffffff;
        background.setColor(keyRgb | 0x60000000);
        background.setCornerRadius(dpToPx(6));
        return background;
    }

    public Drawable makeDismissButtonGlyph() {
        return new DismissGlyphDrawable(mColorNormalText, dpToPx(14));
    }

    public void showLimeToast(CharSequence text) {
        if (text == null || text.length() == 0) return;
        mHandler.showLimeToast(text);
    }

    public void showLimeToastUntilNextKey(CharSequence text) {
        if (text == null || text.length() == 0) return;
        mHandler.showLimeToastUntilNextKey(text);
    }

    public void hideLimeToast() {
        mHandler.hideLimeToast();
    }

    static boolean shouldShowLimeToast(boolean hasWindowToken, CharSequence text) {
        return hasWindowToken && text != null && text.length() > 0;
    }

    static int limeToastYAlignedWithComposingPopup(int anchorTop, int measuredToastHeight,
                                                   int composingPopupHeight) {
        int alignmentHeight = composingPopupHeight > 0 ? composingPopupHeight : measuredToastHeight;
        return anchorTop - alignmentHeight;
    }

    static String dictationDisplayText(DictationState state, String text) {
        if (state == null) {
            return "";
        }
        switch (state) {
            case LISTENING:
                return "請開始說話";
            case PARTIAL:
                return text != null && text.length() > 0 ? text : "辨識中";
            case FINALIZING:
                return text != null && text.length() > 0 ? text : "辨識完成中";
            case ERROR:
                return "語音輸入錯誤";
            case CANCELLED:
            case IDLE:
            default:
                return "";
        }
    }

    static float dictationTextLeft(int availableWidth, float textWidth) {
        return Math.max(0, (availableWidth - textWidth) / 2.0f);
    }

    private void doShowLimeToast(CharSequence text) {
        if (!shouldShowLimeToast(getWindowToken() != null, text)) return;

        // Issue #124: the reverse-lookup toast shows immediately after a commit, but composing's
        // dismiss is posted with a delay, so the composing popup can still be visible here and
        // offset the toast by its stale width. Force-dismiss composing now so the toast always
        // anchors at the left screen edge (popupBaseXInWindow → rowLeft).
        mHandler.forceHideComposing();

        if (mLimeToastTextView == null) {
            mLimeToastTextView = new TextView(mContext);
            mLimeToastTextView.setSingleLine(true);
            // Issue #124: match the composing popup's flat background + height (0 vertical padding),
            // but keep the original horizontal padding — without it longer reverse-lookup results clip.
            int hPad = dpToPx(8);
            mLimeToastTextView.setPadding(hPad, 0, hPad, 0);
            mLimeToastTextView.setBackgroundColor(mColorComposingBackground);
            mLimeToastTextView.setTextColor(mColorComposingText);
        }

        float scaledTextSize =
                mContext.getResources().getDimensionPixelSize(R.dimen.composing_text_size) * mLIMEPref.getFontSize();
        mLimeToastTextView.setTextSize(TypedValue.COMPLEX_UNIT_PX, scaledTextSize);
        mLimeToastTextView.setText(text);
        mLimeToastTextView.measure(MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
                MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED));

        if (mLimeToastPopup == null) {
            mLimeToastPopup = new PopupWindow(mContext);
            mLimeToastPopup.setTouchable(false);
            mLimeToastPopup.setClippingEnabled(false);
            mLimeToastPopup.setContentView(mLimeToastTextView);
            mLimeToastPopup.setBackgroundDrawable(null);
        }

        int toastWidth = mLimeToastTextView.getMeasuredWidth();
        int toastHeight = mLimeToastTextView.getMeasuredHeight();
        int[] offsetInWindow = new int[2];
        getLocationInWindow(offsetInWindow);

        int baseX = popupBaseXInWindow(offsetInWindow[0]);
        int x = baseX;
        int y = offsetInWindow[1] - toastHeight;
        boolean embedded = embeddedComposing != null && embeddedComposing.getVisibility() == VISIBLE;
        if (embedded) {
            int[] composingOffset = new int[2];
            embeddedComposing.getLocationInWindow(composingOffset);
            x = composingOffset[0] + embeddedComposing.getWidth() + dpToPx(8);
            y = composingOffset[1];
        } else {
            if (mComposingTextView != null && mComposingTextView.getVisibility() == VISIBLE) {
                x = baseX + mComposingTextView.getWidth() + dpToPx(8);
            }
        }

        int rightEdge = offsetInWindow[0] + Math.max(getWidth(), 0);
        if (rightEdge > 0) {
            x = Math.max(baseX, Math.min(x, rightEdge - toastWidth));
        }

        try {
            if (mLimeToastPopup.isShowing()) {
                mLimeToastPopup.update(x, y, toastWidth, toastHeight);
            } else {
                mLimeToastPopup.setWidth(toastWidth);
                mLimeToastPopup.setHeight(toastHeight);
                mLimeToastPopup.showAtLocation(this, Gravity.NO_GRAVITY, x, y);
            }
        } catch (Exception e) {
            Log.e(TAG, "Error showing lime toast", e);
        }
    }

    private void doHideLimeToast() {
        if (mLimeToastPopup != null && mLimeToastPopup.isShowing()) {
            mLimeToastPopup.dismiss();
        }
    }

    private int dpToPx(int dp) {
        return Math.round(dp * mContext.getResources().getDisplayMetrics().density);
    }

    public void storePopupDismissButtonWidth(View dismissButton) {
        if (dismissButton == null || mPopupDismissButtonWidth > 0) return;

        int width = dismissButton.getWidth();
        if (width <= 0) width = dismissButton.getMeasuredWidth();
        if (width <= 0 && dismissButton.getLayoutParams() != null) {
            width = dismissButton.getLayoutParams().width;
        }

        if (width > 0) {
            mPopupDismissButtonWidth = width;
        } else {
            dismissButton.post(() -> storePopupDismissButtonWidth(dismissButton));
        }
    }

    private int popupBaseXInWindow(int candidateLeft) {
        int rowLeft = candidateLeft;
        ViewParent parent = getParent();
        if (parent instanceof View) {
            int[] parentOffset = new int[2];
            ((View) parent).getLocationInWindow(parentOffset);
            rowLeft = parentOffset[0];
        }
        return popupBaseX(rowLeft, mPopupDismissButtonWidth);
    }

    // Issue #124 follow-up: the composing/root-key hint popup and the reverse-lookup lime toast
    // anchor at the left screen edge — they must NOT reserve the candidate dismiss-button width.
    // (The dismiss-button reservation belongs to the candidate row layout, not the floating popups.)
    static int popupBaseX(int rowLeft, int dismissWidth) {
        return rowLeft;
    }

    static int popupContentHeight(int popHeight) {
        return popHeight;
    }

    /**
     * Issue #124: keep the in-keyboard floating popups (the composing/root-key hint and the
     * reverse-lookup lime toast) from rising above the candidate row into a host app's
     * bottom-composer input field.
     *
     * Both popups naturally anchor at {@code candidateTopInWindow - popupHeight}, i.e. above the
     * candidate row, and disable clipping so they can draw outside the IME window. In
     * bottom-composer apps (LINE/WeChat/Instagram) that area is the host message input field, so
     * clamping the top down to the candidate row keeps the popup inside the IME-owned area
     * (candidate row + keyboard) instead of covering the host input. The embedded composing view
     * and the expanded candidate popup use separate paths and are unaffected.
     *
     * @param desiredY             the popup's natural top in window coordinates
     * @param candidateTopInWindow the candidate row's top edge in window coordinates
     * @return a top no higher (smaller) than the candidate row's top
     */
    static int clampPopupYToImeArea(int desiredY, int candidateTopInWindow) {
        return Math.max(desiredY, candidateTopInWindow);
    }

    static int popupHeight(int availableSpace, int measuredContentHeight, boolean keyboardViewHidden) {
        if (keyboardViewHidden && measuredContentHeight < availableSpace) {
            return measuredContentHeight;
        }
        return availableSpace;
    }

    static int visibleKeyboardPopupHeight(int availableSpaceBelowCandidateBar, int candidateViewHeight) {
        return availableSpaceBelowCandidateBar + candidateViewHeight;
    }

    static int hiddenKeyboardPopupWindowHeight(int popupContentHeight, int liveCandidateBottomArea) {
        return Math.max(0, popupContentHeight) + Math.max(0, liveCandidateBottomArea);
    }

    static int visibleKeyboardPopupY(int candidateTopOnScreen, int candidateViewHeight) {
        return candidateTopOnScreen + candidateViewHeight;
    }

    static boolean shouldShowComposingPopup(boolean candidateExpanded, boolean viewShown) {
        return viewShown && !candidateExpanded;
    }

    static float liveCandidateTextSize(float configuredTextSize) {
        return configuredTextSize * 0.9f;
    }

    static boolean isExpandEdgeTap(int touchX, int viewWidth, int expandButtonWidth, int totalWidth) {
        return false;
    }

    static FrameLayout.LayoutParams popupFrameContentLayoutParams(int popHeight) {
        return new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT,
                popupContentHeight(popHeight));
    }

    int popupDismissButtonWidth() {
        if (mEditing) return 0;
        if (mPopupDismissButtonWidth > 0) return mPopupDismissButtonWidth;
        return mContext.getResources().getDimensionPixelSize(R.dimen.candidate_dismiss_button_width);
    }

    int popupExpandButtonWidth() {
        if (mEditing && mPopupEditTools != null) return hasNarrowScreen() ? 0 : editToolsWidth(mPopupEditTools);
        return mExpandButtonWidth;
    }

    private void configurePopupOverlayControls(int rowHeight) {
        if (mCandidatePopupContainer == null || rowHeight <= 0) return;
        ImageButton popupDismiss = mCandidatePopupContainer.findViewById(R.id.candidate_dismiss);
        configurePopupOverlayControl(popupDismiss, popupDismissButtonWidth(), rowHeight, Gravity.TOP | Gravity.START);

        ImageButton popupCollapse = mCandidatePopupContainer.findViewById(R.id.candidate_expand_collapse);
        configurePopupOverlayControl(popupCollapse, popupExpandButtonWidth(), rowHeight, Gravity.TOP | Gravity.END);
    }

    private void configurePopupOverlayControl(ImageButton button, int width, int height, int gravity) {
        if (button != null) button.setVisibility(mEditing ? GONE : VISIBLE);
        if (button == null || width <= 0 || height <= 0) return;
        FrameLayout.LayoutParams params;
        ViewGroup.LayoutParams current = button.getLayoutParams();
        if (current instanceof FrameLayout.LayoutParams) {
            params = (FrameLayout.LayoutParams) current;
        } else {
            params = new FrameLayout.LayoutParams(width, height);
        }
        params.width = width;
        params.height = height;
        params.gravity = gravity;
        button.setLayoutParams(params);
    }

    private static class DismissGlyphDrawable extends Drawable {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final int intrinsicSize;

        DismissGlyphDrawable(int color, int intrinsicSize) {
            this.intrinsicSize = intrinsicSize;
            paint.setColor(color);
            paint.setStrokeCap(Paint.Cap.ROUND);
            paint.setStrokeJoin(Paint.Join.ROUND);
            paint.setStyle(Paint.Style.STROKE);
        }

        @Override
        public void draw(@NonNull Canvas canvas) {
            Rect bounds = getBounds();
            float size = Math.min(bounds.width(), bounds.height());
            if (size <= 0) return;

            float half = Math.min(intrinsicSize, size) * 0.34f;
            float centerX = bounds.exactCenterX();
            float centerY = bounds.exactCenterY();
            paint.setStrokeWidth(Math.max(2f, Math.min(intrinsicSize, size) * 0.12f));
            canvas.drawLine(centerX - half, centerY - half,
                    centerX + half, centerY + half, paint);
            canvas.drawLine(centerX + half, centerY - half,
                    centerX - half, centerY + half, paint);
        }

        @Override
        public int getIntrinsicWidth() {
            return intrinsicSize;
        }

        @Override
        public int getIntrinsicHeight() {
            return intrinsicSize;
        }

        @Override
        public void setAlpha(int alpha) {
            paint.setAlpha(alpha);
        }

        @Override
        public void setColorFilter(android.graphics.ColorFilter colorFilter) {
            paint.setColorFilter(colorFilter);
        }

        @Override
        @SuppressWarnings("deprecation")
        public int getOpacity() {
            return PixelFormat.TRANSLUCENT;
        }
    }


    // ---------------------------------------------------------------- Editing mode: ×, 記住新詞 and 編輯字碼. CandidateBarView.swift has the same.

    private boolean mEditing = false, mCanRemember = false, mHasHeld = false;

    /** The system asks for no animation. The badge and the tile stay then. */
    static boolean isMotionReduced(float animatorDurationScale) {
        return animatorDurationScale == 0f;
    }

    /** The held candidate, if the user can remove it. Only it has the × badge. */
    private Mapping mRemovable;
    private final Paint mBadgePaint = new Paint(Paint.ANTI_ALIAS_FLAG);

    boolean isBadged(Mapping candidate) {
        Mapping badged = mCandidateView == this ? mRemovable : mCandidateView.mRemovable;
        return isEditing() && badged != null && candidate.getWord() != null && candidate.getWord().equals(badged.getWord())
                && Objects.equals(candidate.getPword(), badged.getPword());
    }

    /** The room that the badged candidate takes in addition to its word. */
    int badgeRoom(Mapping candidate) {
        return isBadged(candidate) ? dpToPx(6) : 0;
    }

    /** The present angle of the badged candidate, or 0 if nothing moves. */
    float wobbleDegrees() {
        if (!isEditing() || (mCandidateView == this ? mRemovable : mCandidateView.mRemovable) == null
                || isMotionReduced(Settings.Global.getFloat(mContext.getContentResolver(), Settings.Global.ANIMATOR_DURATION_SCALE, 1f))) {
            return 0;
        }
        return (float) (2 * Math.sin((SystemClock.uptimeMillis() % 280) * 2 * Math.PI / 280));
    }

    /**
     * Draws the word of a candidate. The badged one is a highlighted tile with a small × at its top right corner, and it turns around its
     * middle. {@code x} is the start of the text, and {@code width} the width of the cell.
     */
    void drawCandidate(Canvas canvas, Mapping candidate, String text, float x, float y, float width, int top, int bottom, Paint paint,
                       float degrees) {
        if (!isBadged(candidate)) {
            canvas.drawText(text, x, y, paint);
            return;
        }
        int left = Math.round(x) - X_GAP, right = left + Math.round(width);
        canvas.save();
        if (degrees != 0) canvas.rotate(degrees, (left + right) / 2f, (top + bottom) / 2f);
        mDrawableSuggestHighlight.setBounds(left, top, right, bottom);
        mDrawableSuggestHighlight.draw(canvas);
        int color = paint.getColor();
        paint.setColor(mColorNormalTextHighlight);
        canvas.drawText(text, x, y, paint);
        paint.setColor(color);
        float radius = dpToPx(7), centerX = right - radius, centerY = top + radius, arm = radius * 0.4f;
        mBadgePaint.setColor(Color.GRAY);
        canvas.drawCircle(centerX, centerY, radius, mBadgePaint);
        mBadgePaint.setColor(Color.WHITE);
        mBadgePaint.setStrokeWidth(dpToPx(2));
        canvas.drawLine(centerX - arm, centerY - arm, centerX + arm, centerY + arm, mBadgePaint);
        canvas.drawLine(centerX - arm, centerY + arm, centerX + arm, centerY - arm, mBadgePaint);
        canvas.restore();
    }

    /** The present touch started the mode, so it picks nothing. */
    boolean mHeld = false;
    private LinearLayout mPopupEditTools;

    public boolean isEditing() {
        return mCandidateView == this ? mEditing : mCandidateView.isEditing();
    }

    /** What the list shows for a candidate. Null: nothing, because the line above shows the typed keys, and the room is for the phrases. */
    String label(int index, List<Mapping> suggestions) {
        Mapping candidate = suggestions.get(index);
        if (!isEditing()) return candidate.getWord() == null ? null : CandidateExpandedView.displaySuggestion(index, suggestions);
        if (candidate.isComposingCodeRecord()) return null;
        return CandidateExpandedView.displaySuggestion(index, suggestions);
    }

    /** Typed keys get at most a third of the bar, so that the first candidate is readable. A long input loses its start, as on the iPhone. */
    static String shownKeys(String keys, Paint paint, float bar) {
        float room = bar / 3 - X_GAP * 2;
        return bar <= 0 || paint.measureText(keys) <= room ? keys
                : TextUtils.ellipsize(keys, new TextPaint(paint), room, TextUtils.TruncateAt.START).toString();
    }

    /** The label in the bar. The expanded list has room for all keys. Chosen keys, and keys without a candidate, stay complete. */
    private String barLabel(int index, List<Mapping> suggestions) {
        String text = label(index, suggestions);
        return index > 0 || text == null || mSelectedIndex == 0 || suggestions.size() < 2 || !suggestions.get(0).isComposingCodeRecord()
                ? text : shownKeys(text, mCandidatePaint, getWidth());
    }

    /** @param index the held candidate, or -1. False: no mode in this field. */
    boolean startEditing(int index) {
        Mapping held = mSuggestions != null && index >= 0 && index < mSuggestions.size() ? mSuggestions.get(index) : null;
        if (mService == null || !mService.startEditing(held)) return false;
        mService.doVibrateSound(0);
        return true;
    }

    private int indexAt(int x) {
        for (int i = 0; i < mCount; i++) if (x >= mWordX[i] && x < mWordX[i] + mWordWidth[i]) return i;
        return -1;
    }

    /** The held word is gone, so 編輯字碼 has nothing to show. In the main thread. */
    public void setHasHeld(boolean hasHeld) {
        mHasHeld = hasHeld;
        requestLayout();
        if (isExpandedPopupShowing()) doUpdateCandidatePopup();
    }

    /** In the main thread. @param held it goes to the left side, so that it is visible */
    public void setEditing(boolean on, boolean canRemember, Mapping held) {
        if (mEditing == on) return;
        mEditing = on;
        mCanRemember = canRemember;
        mHasHeld = held != null;
        mRemovable = null;
        if (!on) dismissEditToolsRow();
        mSelectedIndex = -1;
        mTouchX = OUT_OF_BOUNDS;
        prepareLayout();
        if (isExpandedPopupShowing()) {
            doUpdateCandidatePopup();
        } else {
            int index = held == null || mSuggestions == null ? -1 : mSuggestions.indexOf(held);
            currentX = on && index >= 0 ? mWordX[index] : 0;
            mTargetScrollX = currentX;
            scrollTo(currentX, 0);
            if (!on && mSuggestions != null && !mSuggestions.isEmpty()) {
                mSelectedIndex = LIMEService.defaultHighlightedCandidateIndex(mSuggestions, false);
            }
        }
        requestLayout();
        invalidate();
    }

    /** @param candidate it gets the × badge, or null for none. In the main thread. */
    public void setRemovable(Mapping candidate) {
        mRemovable = candidate;
        prepareLayout();
        requestLayout();
        invalidate();
        if (isExpandedPopupShowing()) doUpdateCandidatePopup();
    }

    /** In the main thread. */
    public void setCanRemember(boolean canRemember) {
        mCanRemember = canRemember;
        requestLayout();
        if (isExpandedPopupShowing()) doUpdateCandidatePopup();
    }

    /** On a narrow screen the edit buttons have a row of their own, so that the candidates have the whole bar. */
    static boolean isNarrow(int width, float density) {
        return width < 600 * density;
    }

    boolean hasNarrowScreen() {
        return isNarrow(mScreenWidth, mContext.getResources().getDisplayMetrics().density);
    }

    private PopupWindow mToolsRow;

    void dismissEditToolsRow() {
        if (mToolsRow != null) mToolsRow.dismiss();
        mToolsRow = null;
    }

    /** The row of the edit buttons of a narrow screen, directly below the bar, or above it if the keys are hidden. */
    void placeEditToolsRow() {
        if (!mEditing || !hasNarrowScreen() || isExpandedPopupShowing() || getWindowToken() == null) {
            dismissEditToolsRow();
            return;
        }
        boolean isNew = mToolsRow == null;
        if (isNew) {
            LinearLayout tools = makeEditTools();
            tools.setGravity(Gravity.CENTER);
            mToolsRow = new PopupWindow(tools);
            mToolsRow.setClippingEnabled(false);
        }
        showEditTools((LinearLayout) mToolsRow.getContentView());
        int left = anchorInsetLeft(), width = keyboardWidth() - left - anchorInsetRight();
        int[] place = new int[2];
        getLocationInWindow(place);
        boolean above = mService != null && mService.isKeyboardViewHidden();
        int y = above ? place[1] - getHeight() : place[1] + getHeight();
        if (isNew) {
            mToolsRow.setWidth(width);
            mToolsRow.setHeight(getHeight());
            mToolsRow.showAtLocation(getRootView(), Gravity.TOP | Gravity.START, left, y);
        } else mToolsRow.update(left, y, width, getHeight());
    }

    private boolean isExpandedPopupShowing() {
        return mCandidatePopupWindow != null && mCandidatePopupWindow.isShowing();
    }

    /** The word is gone. The list keeps its place, so the user can remove several words. In the main thread. */
    public synchronized void removeWord(String word) {
        if (mSuggestions == null) return;
        mSuggestions.removeIf(candidate -> word.equals(candidate.getWord()));
        mCount = mSuggestions.size();
        mSelectedIndex = -1;
        prepareLayout();
        doUpdateUI();
    }

    /** ＋ 記住新詞, 編輯字碼 and 完成, in the place of the other buttons */
    LinearLayout makeEditTools() {
        LinearLayout tools = new LinearLayout(mContext);
        tools.setBackgroundColor(mColorBackground);
        tools.addView(makeEditTool("＋ 記住新詞", () -> mService.openPhraseEditor()));
        tools.addView(makeEditTool("編輯字碼", () -> mService.openCodeEditor()));
        tools.addView(makeEditTool("完成", () -> mService.endPhraseEditing()));
        tools.setVisibility(GONE);
        return tools;
    }

    private TextView makeEditTool(String text, Runnable action) {
        TextView tool = new TextView(mContext);
        tool.setText(text);
        tool.setTextSize(16);
        tool.setTextColor(mColorNormalText);
        tool.setGravity(Gravity.CENTER);
        tool.setSingleLine(true);
        tool.setPadding(dpToPx(10), 0, dpToPx(10), 0);
        tool.setLayoutParams(new LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.MATCH_PARENT));
        tool.setOnClickListener(view -> {
            if (mService == null) return;
            mService.doVibrateSound(0);
            action.run();
        });
        return tool;
    }

    /** 記住新詞 is not there while 自動學習新詞 is off. */
    void showEditTools(LinearLayout tools) {
        tools.setVisibility(mEditing ? VISIBLE : GONE);
        tools.getChildAt(0).setVisibility(mCanRemember ? VISIBLE : GONE);
        tools.getChildAt(1).setVisibility(mHasHeld ? VISIBLE : GONE);
    }

    /** The editor of 編輯字碼, in the place of {@link #showPhraseEditor}. The caller closes it. */
    public PopupWindow showCodeEditor(String word, List<String> codes, List<String[]> keys, boolean above, CodeEditorView.Listener listener) {
        CodeEditorView editor = new CodeEditorView(mContext, word, codes, keys, mColorNormalText, mColorBackground, listener);
        int left = anchorInsetLeft() + dpToPx(6);
        PopupWindow popup = new PopupWindow(editor, mScreenWidth - left - anchorInsetRight() - dpToPx(6), dpToPx(260));
        popup.setClippingEnabled(false);
        popup.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
        if (getWindowToken() == null) return popup;
        int[] place = new int[2];
        getLocationInWindow(place);
        if (above) popup.showAtLocation(getRootView(), Gravity.BOTTOM | Gravity.START, left, getRootView().getHeight() - place[1] + dpToPx(4));
        else popup.showAtLocation(getRootView(), Gravity.TOP | Gravity.START, left, place[1] + getHeight() + dpToPx(4));
        return popup;
    }

    /** The editor of 記住新詞 below the bar, or above it if the keys are hidden. The caller closes it. */
    public PopupWindow showPhraseEditor(List<LimePhrases.Unit> units, int count, boolean isCommitted, boolean above, PhraseEditorView.Listener listener) {
        PhraseEditorView editor = new PhraseEditorView(mContext, units, count, isCommitted, mColorNormalText, mColorBackground, listener);
        int left = anchorInsetLeft() + dpToPx(6);
        PopupWindow popup = new PopupWindow(editor, mScreenWidth - left - anchorInsetRight() - dpToPx(6), LayoutParams.WRAP_CONTENT);
        popup.setClippingEnabled(false);
        popup.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
        if (getWindowToken() == null) return popup;
        int[] place = new int[2];
        getLocationInWindow(place);
        if (above) popup.showAtLocation(getRootView(), Gravity.BOTTOM | Gravity.START, left, getRootView().getHeight() - place[1] + dpToPx(4));
        else popup.showAtLocation(getRootView(), Gravity.TOP | Gravity.START, left, place[1] + getHeight() + dpToPx(4));
        return popup;
    }

    static int editToolsWidth(View tools) {
        int any = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED);
        tools.measure(any, any);
        return tools.getMeasuredWidth();
    }

    private void configurePopupEditTools(int rowHeight) {
        if (mPopupEditTools == null) {
            mPopupEditTools = makeEditTools();
            ((ViewGroup) mCandidatePopupContainer).addView(mPopupEditTools);
        }
        showEditTools(mPopupEditTools);
        FrameLayout.LayoutParams params;
        if (hasNarrowScreen()) {
            // Below the list, so that the buttons take no room from the candidates.
            mPopupEditTools.setGravity(Gravity.CENTER);
            params = new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, rowHeight, Gravity.BOTTOM);
            params.bottomMargin = navigationBarHeight();
        } else {
            params = new FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, rowHeight, Gravity.TOP | Gravity.END);
        }
        mPopupEditTools.setLayoutParams(params);
    }

    public boolean isCandidateExpanded() {
        return candidateExpanded;
    }

    private boolean mHasRoomForExpanding = true;

    
    /**
     * Check if there's room for expanding the popup in the specified direction.
     * @param expandUpward true to check space above CandidateView, false to check space below
     * @return true if there's enough room (more than 2 * mHeight)
     */
    public boolean hasRoomForExpanding(boolean expandUpward) {
        if (!mCandidatePopupWindow.isShowing()) {
            int[] offsetOnScreen = new int[2];
            this.getLocationOnScreen(offsetOnScreen);
            int candidateViewHeight = getHeight();
            
            if (expandUpward) {
                // Check space above CandidateView
                int availableSpaceAbove = offsetOnScreen[1];
                mHasRoomForExpanding = availableSpaceAbove > 2 * mHeight;
            } else {
                // Check space below CandidateView
                int availableSpaceBelow = mScreenHeight - offsetOnScreen[1] - candidateViewHeight;
                mHasRoomForExpanding = availableSpaceBelow > 2 * mHeight;
            }
        }
        return mHasRoomForExpanding;
    }
    @Deprecated
    public void setTransparentCandidateView(boolean transparent){
        mTransparentCandidateView = transparent;
    }

    /**
     * A connection back to the service to communicate with the text field
     */
    public void setService(LIMEService listener) {
        mService = listener;
    }

    @Override
    public int computeHorizontalScrollRange() {
        return mTotalWidth;
    }

    @Override
    protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
        if (DEBUG)
            Log.i(TAG, "onMeasure()");
        int measuredWidth = resolveSize(mTotalWidth, widthMeasureSpec);

        final int desiredHeight = mHeight;

        // Maximum possible width and desired height
        setMeasuredDimension(measuredWidth,
                resolveSize(desiredHeight, heightMeasureSpec));
    }


    /**
     * If the canvas is null, then only touch calculations are performed to pick the target
     * candidate.
     */
    @Override
    protected synchronized void onDraw(Canvas canvas) {
        doDraw(canvas);
    }

    private void prepareLayout() {
        doDraw(null);
    }

    private void doDraw(Canvas canvas) {


        if (isShowingDictationStatus()) {
            drawDictationStatus(canvas);
            return;
        }
        if (mSuggestions == null) return;
        if (DEBUG)
            Log.i(TAG, "CandidateView:doDraw():Suggestion mCount:" + mCount + " mSuggestions.size:" + mSuggestions.size());
        mTotalWidth = 0;

        updateFontSize();

        if (mBgPadding == null) {
            mBgPadding = new Rect(0, 0, 0, 0);
            if (getBackground() != null) {
                getBackground().getPadding(mBgPadding);
            }
        }

        final int height = mHeight;
        final Rect bgPadding = mBgPadding;
        final Paint candidatePaint = mCandidatePaint;
        final Paint candidateEmojiPaint = mCandidatePaint;
                    candidateEmojiPaint.setTextSize((float) (candidateEmojiPaint.getTextSize() * 0.9));

        final Paint selKeyPaint = mSelKeyPaint;
        final int touchX = mTouchX;
        final int scrollX = getScrollX();
        final boolean scrolled = mScrolled;

        final int textBaseLine = (int) (((height - mCandidatePaint.getTextSize()) / 2) - mCandidatePaint.ascent());

        // Modified by jeremy '10, 3, 29.  Update mselectedindex if touched and build wordX[i] and wordwidth[i]
        int x = 0;
        final int count = mCount; //Cache count here '11,8,18
        String firstLabel = null; // A touch in this loop can choose the typed keys. Their width is the one of this text.
        for (int i = 0; i < count; i++) {
            if (count != mCount || mSuggestions == null || count != mSuggestions.size())
                    //|| mSuggestions.isEmpty()|| i >= mSuggestions.size()) //redundant check
                return;  // mSuggestion is updated, force abort

            String suggestion = barLabel(i, mSuggestions);
            if (i == 0) firstLabel = suggestion;
            float base = (suggestion == null)? 0: candidatePaint.measureText("。");
            float textWidth = (suggestion == null)? 0: candidatePaint.measureText(suggestion);

            if( textWidth < base){
                textWidth = base;
            }


            final int wordWidth = suggestion == null ? 0 : (int) textWidth + X_GAP * 2 + badgeRoom(mSuggestions.get(i));

            mWordX[i] = x;

            mWordWidth[i] = wordWidth;


            // Without a touch, the old scroll position alone must not select anything in a new list.
            if (touchX != OUT_OF_BOUNDS && touchX + scrollX >= x && touchX + scrollX < x + wordWidth && !scrolled) {
                mSelectedIndex = i;
            }
            x += wordWidth;
        }

        mTotalWidth = x;

        if (DEBUG)
            Log.i(TAG, "CandidateView:doDraw():mTotalWidth :" + mTotalWidth + "  this.getWidth():" + this.getWidth());

        //Jeremy '11,8,11. If the candidate list is within 1 page and has more records, get full records first.
        if (mTotalWidth < this.getWidth())
            checkHasMoreRecords();




        // Paint all the suggestions and lines.
        if (canvas != null) {

            // Moved from above by jeremy '10 3, 29. Paint mSelectedindex in highlight here
            if ( count > 0 && mSelectedIndex >= 0) {
                //    candidatePaint.setColor(mColorComposingCode);
                //    canvas.drawRect(mWordX[mSelectedIndex],bgPadding.top, mWordWidth[mSelectedIndex] , height, candidatePaint);

                canvas.translate(mWordX[mSelectedIndex], 0);
                mDrawableSuggestHighlight.setBounds(0, bgPadding.top, mWordWidth[mSelectedIndex], height);
                mDrawableSuggestHighlight.draw(canvas);
                canvas.translate(-mWordX[mSelectedIndex], 0);

            }
            if(mTransparentCandidateView){
                canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR);

                Paint backgroundPaint = new Paint();
                backgroundPaint.setColor(ContextCompat.getColor(mContext, R.color.third_background_light));
                backgroundPaint.setAlpha(33);
                backgroundPaint.setStyle(Paint.Style.FILL);

                canvas.drawRect(0.5f, bgPadding.top, mScreenWidth, height, backgroundPaint);
            }


            final float degrees = wobbleDegrees();
            if (degrees != 0) postInvalidateOnAnimation();

            for (int i = 0; i < count; i++) {

                if (count != mCount || mSuggestions == null || count != mSuggestions.size())
                    //    || mSuggestions.isEmpty() || i >= mSuggestions.size()) //redundant check
                    break;
                if (mWordX[i] + mWordWidth[i] < scrollX || mWordX[i] > scrollX + getWidth()) continue; // Nobody sees it.

                boolean isEmoji = mSuggestions.get(i).isEmojiRecord();
                String suggestion = i == 0 ? firstLabel : label(i, mSuggestions);
                if (suggestion == null) continue;

                int c = i + 1;
                switch (mSuggestions.get(i).getRecordType()) {
                    case Mapping.RECORD_COMPOSING_CODE:
                        if (mSelectedIndex == 0) {

                           if(mTransparentCandidateView){
                               candidatePaint.setColor(mColorInvertedTextTransparent);
                           }else{
                               candidatePaint.setColor(mColorComposingCodeHighlight);
                           }
                        }
                        else candidatePaint.setColor(mColorComposingCode);
                        break;
                    case Mapping.RECORD_CHINESE_PUNCTUATION_SYMBOL:
                    case Mapping.RECORD_RELATED_PHRASE:
                        selKeyPaint.setColor(mColorSelKeyShifted);
                        if(i == mSelectedIndex)
                            candidatePaint.setColor(mColorNormalTextHighlight);
                        else
                            candidatePaint.setColor(mColorNormalText);
                        break;
                    case Mapping.RECORD_EXACT_MATCH_TO_CODE:
                    case Mapping.RECORD_PARTIAL_MATCH_TO_CODE:
                    case Mapping.RECORD_RUNTIME_BUILT_PHRASE:
                    case Mapping.RECORD_ENGLISH_SUGGESTION:
                    default:
                        selKeyPaint.setColor(mColorSelKey);
                        if(i == mSelectedIndex)
                            candidatePaint.setColor(mColorNormalTextHighlight);
                        else
                            candidatePaint.setColor(mColorNormalText);
                        break;

                }

                if(isEmoji){
                    canvas.drawText(suggestion, mWordX[i] + X_GAP, Math.round(textBaseLine*0.95), candidateEmojiPaint);
                }else{
                    drawCandidate(canvas, mSuggestions.get(i), suggestion, mWordX[i] + X_GAP, textBaseLine, mWordWidth[i], bgPadding.top, height,
                            candidatePaint, degrees);
                }
                if (mShowNumber) {
                    //Jeremy '11,6,17 changed from <=10 to mDisplaySelkey length. The length maybe 11 or 12 if shifted with space.
                    if (c <= mDisplaySelkey.length()) {
                        //Jeremy '11,6,11 Drawing text using relative font dimensions.
                        canvas.drawText(mDisplaySelkey.substring(c - 1, c),
                                mWordX[i] + mWordWidth[i] - height * 0.3f, height * 0.4f, selKeyPaint);
                    }
                }
                //Draw spacer
                candidatePaint.setColor(mColorSpacer);
                canvas.drawLine(mWordX[i] + mWordWidth[i] + 0.5f, bgPadding.top + ((float) mVerticalPadding /2), mWordX[i] + mWordWidth[i] + 0.5f, height - ((float) mVerticalPadding /2), candidatePaint);
                candidatePaint.setFakeBoldText(false);

            }

            if (mTargetScrollX != getScrollX()) {
                if (DEBUG)
                    Log.i(TAG, "CandidateView:doDraw():mTargetScrollX :" + mTargetScrollX + "  getScrollX():" + getScrollX());
                scrollToTarget();
            }


        }


    }


    private void checkHasMoreRecords() {
        if (DEBUG)
            Log.i(TAG, "checkHasMoreRecords(), waitingForMoreRecords = " + waitingForMoreRecords);

        if (waitingForMoreRecords)
            return; //Jeremy '12,7,6 avoid repeated calls of requestFullrecords().
        if (!isNearEnd()) return;
        if (mSuggestions != null && !mSuggestions.isEmpty() &&
                mSuggestions.get(mSuggestions.size() - 1).getCode() != null &&
                mSuggestions.get(mSuggestions.size() - 1).isHasMoreRecordsMarkRecord()) {  //getCode().equals("has_more_records")) {
            waitingForMoreRecords = true;
            Thread updatingThread = new Thread() {

                public void run() {
                    mService.requestFullRecords(mSuggestions.get(0).isRelatedPhraseRecord());
                }
            };
            updatingThread.start();
        }
    }

    private boolean isNearEnd() {
        if (mCount <= FIRST_LIST) return true;
        if (mCandidatePopupWindow == null || !mCandidatePopupWindow.isShowing()) return getScrollX() + 2 * getWidth() >= mTotalWidth;
        return mPopupScrollView.getScrollY() + 2 * mPopupScrollView.getHeight() >= mPopupCandidateView.getHeight();
    }

    private void scrollToTarget() {
        int sx = getScrollX();
        if (mTargetScrollX > sx) {
            sx += SCROLL_PIXELS;
            if (sx >= mTargetScrollX) {
                sx = mTargetScrollX;
                requestLayout();
            }
        } else {
            sx -= SCROLL_PIXELS;
            if (sx <= mTargetScrollX) {
                sx = mTargetScrollX;
                requestLayout();
            }
        }
        scrollTo(sx, getScrollY());

        invalidate();
    }


    public void setSuggestions(List<Mapping> suggestions, boolean showNumber, String displaySelkey) {
        mDisplaySelkey = displaySelkey;
        setSuggestions(suggestions, showNumber);

    }

    public void setSuggestionsWithoutHighlight(List<Mapping> suggestions, boolean showNumber, String displaySelkey) {
        mDisplaySelkey = displaySelkey;
        setSuggestions(suggestions, showNumber, false);
    }

    public synchronized void setSuggestions(List<Mapping> suggestions, boolean showNumber) {
        setSuggestions(suggestions, showNumber, true);
    }

    private synchronized void setSuggestions(List<Mapping> suggestions, boolean showNumber, boolean seedDefaultSelection) {
        //clear();
        //Jeremy '11,8,14 moved from clear();
        if (DEBUG)
            Log.i(TAG, "setSuggestions()");

        Resources res = mContext.getResources();

        configHeight = (int) (res.getDimensionPixelSize(
                R.dimen.candidate_stripe_height) * mLIMEPref.getFontSize());
        mVerticalPadding = (int) (res.getDimensionPixelSize(R.dimen.candidate_vertical_padding) * mLIMEPref.getFontSize());
        mHeight = configHeight + mVerticalPadding;

        if (!waitingForMoreRecords) currentX = 0;
        mTouchX = OUT_OF_BOUNDS;
        mCount = 0;
        mSelectedIndex = -1;

        if (mLIMEPref.getDisablePhysicalSelKeyOption()) {
            showNumber = true;
        }

        mShowNumber = showNumber;

        if (mShowNumber)
            X_GAP = (int) (res.getDimensionPixelSize(R.dimen.candidate_font_size) * 0.35f);//13;
        else
            X_GAP = (int) (res.getDimensionPixelSize(R.dimen.candidate_font_size) * 0.25f);


        if (suggestions != null) {
            mSuggestions = new ArrayList<>(); // lime-core can give more than 1,000 results.
            // doDraw needs exactly the words that it shows.
            for (Mapping suggestion : suggestions) {
                if (suggestion != null && suggestion.getWord() != null) {
                    mSuggestions.add(suggestion);
                }
            }

            if (!mSuggestions.isEmpty()) {
                // Add by Jeremy '10, 3, 29
                if (mWordX.length < mSuggestions.size()) {
                    mWordX = Arrays.copyOf(mWordX, mSuggestions.size());
                    mWordWidth = Arrays.copyOf(mWordWidth, mSuggestions.size());
                }
                mCount = mSuggestions.size();

                if (DEBUG)
                    Log.i(TAG, "setSuggestions():mSuggestions.size():" + mSuggestions.size()
                            + " mCount=" + mCount);

                if (seedDefaultSelection) {
                    mSelectedIndex = LIMEService.defaultHighlightedCandidateIndex(mSuggestions, false);
                }
            } else {
                if (DEBUG)
                    Log.i(TAG, "setSuggestions():mSuggestions=null");
            }
        } else {
            mSuggestions = new ArrayList<>();
            hideCandidatePopup();
        }

        prepareLayout();


        mHandler.updateUI(0);


    }


    // synchronized: clearSuggestions() calls this from the English-prediction query thread;
    // an unlocked mSuggestions.clear() corrupts the LinkedList node walk in doDraw's
    // mSuggestions.get(i) on the UI thread (Vitals NPE in LinkedList.node). Same instance
    // monitor as onDraw/setSuggestions; everything UI-facing below is an async mHandler post,
    // so holding the monitor here cannot deadlock against the main thread.
    public synchronized void clear() {
        if (DEBUG) Log.i(TAG, "clear()");
        mDictationState = DictationState.IDLE;
        mDictationText = "";
        //mHeight =0; //Jeremy '12,5,6 hide candidate bar when candidateview is fixed.
        if (mSuggestions != null) mSuggestions.clear();
        mCount = 0;
        // Jeremy 11,8,14 close all popup on clear
        setComposingText("");
        mTargetScrollX = 0;
        mTotalWidth = 0;
        hideComposing();


        prepareLayout();
        mHandler.updateUI(0);

        Resources r = mContext.getResources();
        configHeight = (int) (r.getDimensionPixelSize(
                R.dimen.candidate_stripe_height) * mLIMEPref.getFontSize());
        mVerticalPadding = (int) (r.getDimensionPixelSize(R.dimen.candidate_vertical_padding) * mLIMEPref.getFontSize());
        configHeight = (int) (r.getDimensionPixelSize(R.dimen.candidate_stripe_height) * mLIMEPref.getFontSize());
        mHeight = configHeight + mVerticalPadding;

    }
    public boolean isEmpty(){
        return mCount == 0 && !isShowingDictationStatus();
    }

    public void startVoiceInput(){
        if(mService!=null)
            mService.startVoiceInput();
    }

    //Jeremy '12,5,6 hide candidate bar when candidateView is fixed.
    public void forceHide() {
        if (DEBUG)
            Log.i(TAG, "forceHide()");
        mHeight = 0;
        mDictationState = DictationState.IDLE;
        mDictationText = "";
        //clear();
        //resetWidth();// will cause wrong thread exception. clear() will call updateUI() and will do resetWidth
        mSuggestions = EMPTY_LIST;
        // Jeremy 11,8,14 close all popup on clear
        setComposingText("");
        mTargetScrollX = 0;
        mTotalWidth = 0;
        mHandler.dismissComposing(0);
        mHandler.updateUI(0);

    }

    @Override
    public boolean onTouchEvent(@NonNull MotionEvent me) {
        if (DEBUG)
            Log.i(TAG, "OnTouchEvent() action = " + me.getActionMasked());
        if (mGestureDetector != null && mGestureDetector.onTouchEvent(me)) {
            if (DEBUG)
                Log.i(TAG, "OnTouchEvent() event processed by mGestureDetector");
            return true;
        }

        int action = me.getActionMasked();
        int x = (int) me.getX();
        int y = (int) me.getY();
        mTouchX = x;
        switch (action) {
            case MotionEvent.ACTION_DOWN:
                mScrolled = false;
                mHeld = false;
                invalidate();
                break;
            case MotionEvent.ACTION_MOVE:
                if (y <= 0 && !mEditing) {
                    // Fling up!?
                    if (mSelectedIndex >= 0) {
                        takeSelectedSuggestion(true);
                        mSelectedIndex = -1;
                    }
                }
                invalidate();
                break;
            case MotionEvent.ACTION_UP:
                if (DEBUG)
                    Log.i(TAG, "OnTouchEvent():MotionEvent.ACTION_UP, mScrolled=" + mScrolled + "; mSelectedIndex = " + mSelectedIndex);
                if (!mScrolled && isExpandEdgeTap(x, getWidth(), mExpandButtonWidth, mTotalWidth)) {
                    mSelectedIndex = -1;
                    removeHighlight();
                    showCandidatePopup();
                    performClick();
                    return true;
                }
                if (!mScrolled && !mHeld) {
                    // A short tap can end before the next drawing, which finds the touched word otherwise.
                    int touched = indexAt(x + getScrollX());
                    if (touched >= 0 || mEditing) mSelectedIndex = touched;
                    if (mSelectedIndex >= 0) {
                        takeSelectedSuggestion(true);
                    }
                }
                mSelectedIndex = -1;
                removeHighlight();
                requestLayout();

                if (!hasSlide) {
                    if (goLeft) {
                        scrollPrev();
                    }
                    if (goRight) {
                        scrollNext();
                    }
                }
                performClick();
                break;
        }

        return true;
    }

    @Override
    public boolean performClick() {
        // Calls the super implementation, which generates an AccessibilityEvent
        // and calls the onClick() listener on the view, if any
        super.performClick();
        return true;
    }

    public void scrollPrev() {
        int i = 0;
        //final int mCount = mSuggestions.size();
        int firstItem = 0; // Actually just before the first item, if at the boundary
        while (i < mCount) {
            if (mWordX[i] < currentX
                    && mWordX[i] + mWordWidth[i] >= currentX - 1) {
                firstItem = i;
                break;
            }
            i++;
        }
        int leftEdge = mWordX[firstItem] + mWordWidth[firstItem] - getWidth();
        if (leftEdge < 0) {
            leftEdge = 0;
        }
        currentX = leftEdge;
        updateScrollPosition(leftEdge);
    }


    public void scrollNext() {
        if (DEBUG)
            Log.i(TAG, "scrollNext(), currentX = " + currentX + ", mSelectedIndex = " + mSelectedIndex);
        checkHasMoreRecords(); //Jeremy '12,7,6 check if has more records before scroll
        int i = 0;
        int targetX = currentX;
        //final int mCount = mSuggestions.size();
        int rightEdge = currentX + getWidth();
        while (i < mCount) {
            if (mWordX[i] <= rightEdge &&
                    mWordX[i] + mWordWidth[i] >= rightEdge) {
                targetX = Math.min(mWordX[i], mTotalWidth - getWidth());
                currentX = mWordX[i];
                break;
            }
            i++;
        }
        if (DEBUG)
            Log.i(TAG, "scrollNext(), new currentX = " + currentX + ", new mSelectedIndex = " + mSelectedIndex);
        updateScrollPosition(targetX);
    }

    private void updateScrollPosition(int targetX) {
        if (targetX != mTouchX) {
            mTargetScrollX = targetX;
            requestLayout();
            invalidate();
            mScrolled = true;
        }
    }

    //Add by Jeremy '10, 3, 29 for DPAD (physical keyboard) selection.
    public void selectNext() {
        if (DEBUG)
            Log.i(TAG, "selectNext(), currentX = " + currentX + ", mSelectedIndex = " + mSelectedIndex);
        if (mSuggestions == null) return;
        if (mCandidatePopupWindow != null && mCandidatePopupWindow.isShowing()) {
            mPopupCandidateView.selectNext();
        } else {
            if (mSelectedIndex < mCount - 1) {
                mSelectedIndex++;
                if (mWordX[mSelectedIndex] + mWordWidth[mSelectedIndex] > currentX + getWidth())
                    scrollNext();
                //Jeremy '12,7,6 if the selected index is not in current visible area, set the selected index to the fist item visible
                int rightEdge = currentX + getWidth();
                if (mWordX[mSelectedIndex] < currentX ||
                        mWordX[mSelectedIndex] + mWordWidth[mSelectedIndex] > rightEdge) {
                    for (int i = 0; i < mCount - 1; i++)
                        if (mWordX[i] >= currentX) {
                            mSelectedIndex = i;
                            break;
                        }
                }
            }
            invalidate();
        }
    }

    public void selectPrev() {
        if (DEBUG)
            Log.i(TAG, "selectPrev(), currentX = " + currentX + ", mSelectedIndex = " + mSelectedIndex);
        if (mSuggestions == null) return;
        if (mCandidatePopupWindow != null && mCandidatePopupWindow.isShowing()) {
            mPopupCandidateView.selectPrev();
        } else {
            if (mSelectedIndex > 0) {
                mSelectedIndex--;
                if (mWordX[mSelectedIndex] < currentX) scrollPrev();

            }
            //Jeremy '12,7,6 if the selected index is not in current visible area, set the selected index to the last item visible
            int rightEdge = currentX + getWidth();
            if (mSelectedIndex == -1 ||
                    mWordX[mSelectedIndex] < currentX ||
                    mWordX[mSelectedIndex] + mWordWidth[mSelectedIndex] > rightEdge) {
                int i = mCount - 2;
                while (i >=0) {//< mCount - 1) {  Jeremy '25/12/10 fixed for infinite loop risk
                    if (mWordX[i] + mWordWidth[i] <= rightEdge) {
                        mSelectedIndex = i;
                        break;
                    }
                    i--;
                }
            }
            invalidate();
        }
    }

    //Jeremy '11,8,28
    public void selectNextRow() {
        if (mSuggestions == null) return;
        if (mCandidatePopupWindow != null && mCandidatePopupWindow.isShowing())
            mPopupCandidateView.selectNextRow();
        else if (mScreenWidth < mTotalWidth)
            showCandidatePopup();

    }

  public void selectPrevRow() {
        if (mSuggestions == null) return;
        if (mCandidatePopupWindow != null && mCandidatePopupWindow.isShowing())
            mPopupCandidateView.selectPrevRow();

    }

    public boolean takeSuggstionAtIndex(int index) {
        if (DEBUG) {
            Log.i(TAG, "takeSuggestion():mSelectedIndex:" + mSelectedIndex);
        }


        if (mSuggestions != null && index >= 0 && index < mSuggestions.size()) {
            if (mEditing) {
                Mapping candidate = mSuggestions.get(index);
                if (isBadged(candidate)) mService.removeLearned(candidate);
                else mService.pickWhileEditing(index);
                return true;
            }
            mService.pickCandidateManually(index);
            return true;  // Selection picked
        } else
            return false;
    }

    public boolean takeSelectedSuggestion() {
        return this.takeSelectedSuggestion(false);
    }

    public void showDictationStatus(DictationState state, String text) {
        mHandler.cancelDictationErrorTimeout();
        mDictationState = state == null ? DictationState.IDLE : state;
        mDictationText = text == null ? "" : text;
        if (mDictationState == DictationState.IDLE || mDictationState == DictationState.CANCELLED) {
            clearDictationStatus();
            return;
        }
        if (mSuggestions != null) {
            mSuggestions.clear();
        }
        mCount = 0;
        mTargetScrollX = 0;
        prepareLayout();
        mHandler.updateUI(0);
    }

    public void clearDictationStatus() {
        mHandler.cancelDictationErrorTimeout();
        mDictationState = DictationState.IDLE;
        mDictationText = "";
        mHandler.updateUI(0);
    }

    public void showDictationErrorTemporarily() {
        showDictationStatus(DictationState.ERROR, null);
        mHandler.scheduleDictationErrorTimeout();
    }

    public boolean clearDictationErrorIfShowing() {
        if (mDictationState != DictationState.ERROR) {
            return false;
        }
        clearDictationStatus();
        return true;
    }

    public boolean isShowingDictationStatus() {
        return mDictationState != null
                && mDictationState != DictationState.IDLE
                && mDictationState != DictationState.CANCELLED;
    }

    private void drawDictationStatus(Canvas canvas) {
        updateFontSize();
        if (mBgPadding == null) {
            mBgPadding = new Rect(0, 0, 0, 0);
            if (getBackground() != null) {
                getBackground().getPadding(mBgPadding);
            }
        }

        String displayText = dictationDisplayText(mDictationState, mDictationText);
        if (displayText.length() == 0) {
            mTotalWidth = 0;
            return;
        }

        final Rect bgPadding = mBgPadding;
        float base = mCandidatePaint.measureText("。");
        float textWidth = mCandidatePaint.measureText(displayText);
        if (textWidth < base) {
            textWidth = base;
        }
        final int wordWidth = (int) textWidth + X_GAP * 2;
        int availableWidth = getWidth() > 0 ? getWidth() : mScreenWidth;
        mWordX[0] = Math.max(0, (int) dictationTextLeft(availableWidth, textWidth) - X_GAP);
        mWordWidth[0] = wordWidth;
        mTotalWidth = availableWidth;
        if (canvas == null) {
            return;
        }

        if(mTransparentCandidateView){
            canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR);

            Paint backgroundPaint = new Paint();
            backgroundPaint.setColor(ContextCompat.getColor(mContext, R.color.third_background_light));
            backgroundPaint.setAlpha(33);
            backgroundPaint.setStyle(Paint.Style.FILL);

            canvas.drawRect(0.5f, bgPadding.top, mScreenWidth, mHeight, backgroundPaint);
        }

        mCandidatePaint.setColor(mColorNormalText);
        int textBaseLine = (int) (((mHeight - mCandidatePaint.getTextSize()) / 2) - mCandidatePaint.ascent());
        canvas.drawText(displayText, mWordX[0] + X_GAP, textBaseLine, mCandidatePaint);
        mCandidatePaint.setFakeBoldText(false);
    }

    public boolean takeSelectedSuggestion(boolean vibrateSound) {
        if (DEBUG) {
            Log.i(TAG, "takeSelectedSuggestion():mSelectedIndex:" + mSelectedIndex);
        }
        //Jeremy '11,9,1 do vibrate and sound on suggestion picked from candidateview
        if (vibrateSound) mService.doVibrateSound(0);
        hideComposing(); //Jeremy '12,5,6
        if (mCandidatePopupWindow != null && mCandidatePopupWindow.isShowing()) {
            int index = mPopupCandidateView.mSelectedIndex;
            // A removal keeps the expanded list. A pick closes it, also in the editing mode.
            boolean isPick = !mEditing || (mSuggestions != null && index >= 0 && index < mSuggestions.size()
                    && !isBadged(mSuggestions.get(index)));
            if (isPick) hideCandidatePopup();
            return takeSuggstionAtIndex(mPopupCandidateView.mSelectedIndex);
        } else
            return takeSuggstionAtIndex(mSelectedIndex);

    }

    /**
     * For flick through from keyboard, call this method with the x coordinate of the flick
     * gesture.
     */
    /*public void takeSuggestionAt(float x) {

        mTouchX = (int) x;
        // To detect candidate
        onDraw(null);
        takeSelectedSuggestion();
        invalidate();
    }*/
    private void removeHighlight() {
        mTouchX = OUT_OF_BOUNDS;
        invalidate();
    }

    @Override
    public void onDetachedFromWindow() {
        if (DEBUG) Log.i(TAG, "onDetachedFromWindow() ");
        mHandler.cancelCandidatePopupShow();
        super.onDetachedFromWindow();
        dismissEditToolsRow();
        hideComposing();
        hideCandidatePopup();
    }

    @Override
    public void onClick(View v) {
        if (mService != null) {
            mService.doVibrateSound(0);
        }
        dismissComposingFromCandidate();
    }


}
