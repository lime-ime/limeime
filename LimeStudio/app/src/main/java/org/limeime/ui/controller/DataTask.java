package org.limeime.ui.controller;

import androidx.annotation.Nullable;
import androidx.lifecycle.LifecycleOwner;
import androidx.lifecycle.LiveData;
import androidx.lifecycle.MutableLiveData;

/**
 * An import, restore, reset or backup. In the whole app only one runs at a time.
 *
 * <p>It belongs to no screen, so it goes on when the user turns the phone or leaves the page. Each screen
 * asks here what runs now.
 */
public final class DataTask {

    /** What a screen has to show */
    public static final class State {
        /** The text of the running task, or null if none runs */
        @Nullable public final String progress;
        final int finished;

        private State(@Nullable String progress, int finished) {
            this.progress = progress;
            this.finished = finished;
        }
    }

    private static final MutableLiveData<State> state = new MutableLiveData<>();
    private static DataTask running;
    private static int finished;
    private static String result;

    private DataTask() { }

    /** @return null if another task runs. Otherwise the caller must call {@link #end} in every case. */
    @Nullable
    static DataTask begin(String progress) {
        synchronized (DataTask.class) {
            if (running != null) return null;
            running = new DataTask();
            result = null;
            state.postValue(new State(progress, finished));
            return running;
        }
    }

    void end() {
        end(null);
    }

    /** @param text for the page of the database, also if the user opens it only later. May be null. */
    void end(@Nullable String text) {
        synchronized (DataTask.class) {
            if (running != this) return; // It has ended already.
            running = null;
            result = text;
            state.postValue(new State(null, ++finished));
        }
    }

    public static boolean isRunning() {
        synchronized (DataTask.class) {
            return running != null;
        }
    }

    public static LiveData<State> state() {
        return state;
    }

    /** The result of the last task, once. */
    @Nullable
    public static String takeResult() {
        synchronized (DataTask.class) {
            String text = result;
            result = null;
            return text;
        }
    }

    /** For a page with data that a task can change. Call this before the page loads them. */
    public static void onFinish(LifecycleOwner owner, Runnable reload) {
        int[] seen = new int[1];
        synchronized (DataTask.class) {
            seen[0] = finished;
        }
        state.observe(owner, now -> {
            if (now.progress != null || now.finished == seen[0]) return;
            seen[0] = now.finished;
            reload.run();
        });
    }
}
