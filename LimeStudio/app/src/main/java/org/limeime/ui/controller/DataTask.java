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
        /** True while the user can stop it with {@link #cancel} */
        public final boolean cancellable;
        final int finished;

        private State(@Nullable String progress, boolean cancellable, int finished) {
            this.progress = progress;
            this.cancellable = cancellable;
            this.finished = finished;
        }
    }

    private static final MutableLiveData<State> state = new MutableLiveData<>();
    private static DataTask running;
    private static int finished;
    private static String result;

    @Nullable private final String progress;
    private boolean cancellable;
    private final boolean quiet;
    private final Runnable next;

    private DataTask(@Nullable String progress, boolean cancellable, boolean quiet, Runnable next) {
        this.progress = progress;
        this.cancellable = cancellable;
        this.quiet = quiet;
        this.next = next;
    }

    /** @return null if another task runs. Otherwise the caller must call {@link #end} in every case. */
    @Nullable
    static DataTask begin(String progress, boolean cancellable) {
        return begin(progress, cancellable, null);
    }

    /** @param next runs after the end of the task. It must not wait. */
    @Nullable
    static DataTask begin(String progress, boolean cancellable, @Nullable Runnable next) {
        return begin(new DataTask(progress, cancellable, false, next));
    }

    /**
     * For work that LIME starts itself. The user sees nothing of it, and can use all pages. The result of the last task stays
     * for the page of the database. Its end is told as for each task, so that the pages load the new data.
     */
    @Nullable
    static DataTask beginQuietly() {
        return begin(new DataTask(null, false, true, null));
    }

    private static DataTask begin(DataTask task) {
        synchronized (DataTask.class) {
            if (running != null) return null;
            running = task;
            if (task.quiet) return running;
            result = null;
            state.postValue(new State(task.progress, task.cancellable, finished));
            return running;
        }
    }

    /** Ends the task at once if nothing has changed yet. Its thread finds out with {@link #hasEnded} or {@link #commit}. */
    public static void cancel() {
        synchronized (DataTask.class) {
            if (running != null && running.cancellable) running.end();
        }
    }

    boolean hasEnded() {
        synchronized (DataTask.class) {
            return running != this;
        }
    }

    /** From now on the user cannot cancel. @return false if that has happened already */
    boolean commit() {
        synchronized (DataTask.class) {
            if (running != this) return false;
            cancellable = false;
            state.postValue(new State(progress, false, finished));
            return true;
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
            if (!quiet) result = text;
            state.postValue(new State(null, false, ++finished));
        }
        if (next != null) next.run();
    }

    public static boolean isRunning() {
        synchronized (DataTask.class) {
            return running != null;
        }
    }

    /** @return true if the running task is one that the user has not started and does not see */
    static boolean isQuiet() {
        synchronized (DataTask.class) {
            return running != null && running.quiet;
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
