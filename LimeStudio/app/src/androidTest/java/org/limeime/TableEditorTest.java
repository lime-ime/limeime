package org.limeime;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.view.ContextThemeWrapper;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.TextView;

import androidx.recyclerview.widget.LinearLayoutManager;
import androidx.recyclerview.widget.RecyclerView;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.data.Record;
import org.limeime.data.Related;
import org.limeime.ui.view.ManageImAdapter;
import org.limeime.ui.view.ManageRelatedAdapter;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;

/** The lists of the records and of the related words, and their pages, show no number. */
@RunWith(AndroidJUnit4.class)
public class TableEditorTest {
    private final Context context = new ContextThemeWrapper(InstrumentationRegistry.getInstrumentation().getTargetContext(), R.style.AppTheme);

    @Test
    public void theListOfRecordsHasOnlyTheCodeAndTheWord() {
        Record record = new Record();
        record.setId("1");
        record.setCode("su3");
        record.setCodeorig("su3");
        record.setWord("你");
        record.setScore(4321);
        record.setBasescore(8765);
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            ManageImAdapter adapter = new ManageImAdapter();
            adapter.submitList(Collections.singletonList(record));
            assertEquals(Arrays.asList("su3", "你"), firstRow(adapter));
        });
    }

    @Test
    public void theListOfRelatedWordsHasOnlyTheTwoWords() {
        Related pair = new Related();
        pair.setId("1");
        pair.setPword("你好");
        pair.setCword("世界");
        pair.setUserscore(4321);
        pair.setBasescore(8765);
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            ManageRelatedAdapter adapter = new ManageRelatedAdapter(null);
            adapter.submitList(Collections.singletonList(pair));
            assertEquals(Arrays.asList("你好", "世界"), firstRow(adapter));
        });
    }

    @Test
    public void thePagesHaveTwoFieldsAndNoOtherText() {
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            for (int page : new int[]{R.layout.sheet_manage_im_add, R.layout.sheet_manage_related_add}) assertPage(page, R.id.btn_cancel, R.id.btn_save);
            for (int page : new int[]{R.layout.sheet_manage_im_edit, R.layout.sheet_manage_related_edit}) assertPage(page, R.id.btn_cancel, R.id.btn_delete, R.id.btn_save);
        });
    }

    /** The title, two fields, and these buttons */
    private void assertPage(int layout, int... buttons) {
        String name = context.getResources().getResourceEntryName(layout);
        List<TextView> texts = texts(LayoutInflater.from(context).inflate(layout, new FrameLayout(context), false));
        int fields = 0;
        List<Integer> found = new ArrayList<>(), expected = new ArrayList<>();
        for (int button : buttons) expected.add(button);
        for (TextView text : texts) {
            if (text instanceof android.widget.EditText) fields++;
            else if (text instanceof android.widget.Button) found.add(text.getId());
            else if (text.getText().length() > 0) assertTrue(name + ": " + text.getText(), text.getId() == R.id.sheet_title || text.getId() == R.id.sheet_subtitle);
        }
        Collections.sort(found);
        Collections.sort(expected);
        assertEquals(name, expected, found);
        assertEquals(name, 2, fields);
    }

    private <H extends RecyclerView.ViewHolder> List<String> firstRow(RecyclerView.Adapter<H> adapter) {
        RecyclerView list = new RecyclerView(context);
        list.setLayoutManager(new LinearLayoutManager(context));
        H row = adapter.createViewHolder(list, 0);
        adapter.bindViewHolder(row, 0);
        List<String> all = new ArrayList<>();
        for (TextView text : texts(row.itemView)) all.add(text.getText().toString());
        return all;
    }

    private static List<TextView> texts(View view) {
        List<TextView> all = new ArrayList<>();
        if (view instanceof TextView) all.add((TextView) view);
        else if (view instanceof ViewGroup) {
            for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) all.addAll(texts(((ViewGroup) view).getChildAt(i)));
        }
        return all;
    }
}
