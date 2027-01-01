package org.limeime.ui.view;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.text.InputType;
import android.util.TypedValue;
import android.util.Log;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.AdapterView;
import android.widget.ArrayAdapter;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.Spinner;
import android.widget.TextView;
import android.widget.Toast;

import androidx.activity.OnBackPressedCallback;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.core.widget.NestedScrollView;
import androidx.fragment.app.Fragment;
import androidx.preference.PreferenceManager;

import com.google.android.material.appbar.MaterialToolbar;
import com.google.android.material.button.MaterialButton;
import com.google.android.material.switchmaterial.SwitchMaterial;

import org.limeime.BuildConfig;
import org.limeime.R;
import org.limeime.SearchServer;
import org.limeime.data.ImConfig;
import org.limeime.data.Keyboard;
import org.limeime.global.LIME;
import org.limeime.global.LIMEPreferenceManager;
import org.limeime.limedb.SharedTables;
import org.limeime.ui.LIMESettings;
import org.limeime.ui.controller.ManageImController;

import java.util.List;

/**
 * Per-IM detail screen shown in the detail pane of TwoPaneHostFragment.
 *
 * <p>Displays IM info (name, record count), keyboard layout picker,
 * link to ManageImFragment, options, and a remove button stub.
 */
public class ImDetailFragment extends Fragment {

    private static final String TAG = "ImDetailFragment";
    private static final String ARG_IM_CODE = "im_code";
    private static final String ARG_IM_DESC = "im_desc";

    private Activity activity;
    private ManageImController manageImController;

    private String tableCode;
    private String imDesc;

    private TextView tvImName;
    private TextView tvImRecords;
    private TextView txtImVersion;
    private TextView txtImEndkey;
    private TextView tvKeyboardValue;
    private Spinner spinnerPhonetic;
    private TextView tvHeading;

    public static ImDetailFragment newInstance(ImConfig im) {
        ImDetailFragment f = new ImDetailFragment();
        Bundle args = new Bundle();
        args.putString(ARG_IM_CODE, im.getCode());
        args.putString(ARG_IM_DESC, im.getDesc());
        f.setArguments(args);
        return f;
    }

    @Override
    public void onCreate(@Nullable Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        if (getArguments() != null) {
            tableCode = getArguments().getString(ARG_IM_CODE);
            imDesc = getArguments().getString(ARG_IM_DESC);
        }
    }

    @Nullable
    @Override
    public View onCreateView(@NonNull LayoutInflater inflater, @Nullable ViewGroup container,
                             @Nullable Bundle savedInstanceState) {
        activity = getActivity();

        if (activity instanceof LIMESettings) {
            manageImController = ((LIMESettings) activity).getManageImController();
        } else {
            Log.w(TAG, "Activity is not LIMESettings; ManageImController unavailable");
        }

        View rootView = inflater.inflate(R.layout.fragment_im_detail, container, false);
        NestedScrollView scrollView = rootView.findViewById(R.id.im_detail_scroll);
        if (scrollView != null) {
            ScrollableTabHelper.applyToNestedScrollView(activity, scrollView);
        }

        // Toolbar with back navigation (title is rendered by tv_im_detail_heading below)
        MaterialToolbar toolbar = rootView.findViewById(R.id.im_detail_toolbar);
        toolbar.setClickable(true);
        toolbar.setFocusable(true);
        toolbar.setTitle("");

        tvHeading = rootView.findViewById(R.id.tv_im_detail_heading);
        if (tvHeading != null) {
            tvHeading.setText(imDesc != null ? imDesc : "");
        }
        toolbar.setNavigationOnClickListener(v -> {
            Fragment host = getParentFragment();
            if (host != null) {
                host.getChildFragmentManager().popBackStack();
            }
        });
        // Also register OnBackPressedCallback because SlidingPaneLayout may intercept toolbar taps
        requireActivity().getOnBackPressedDispatcher().addCallback(
                getViewLifecycleOwner(),
                new OnBackPressedCallback(true) {
                    @Override
                    public void handleOnBackPressed() {
                        Fragment host = getParentFragment();
                        if (host != null) {
                            host.getChildFragmentManager().popBackStack();
                        }
                    }
                });

        tvImName = rootView.findViewById(R.id.tv_im_name);
        tvImRecords = rootView.findViewById(R.id.tv_im_records);
        txtImVersion = rootView.findViewById(R.id.txtImVersion);
        txtImEndkey = rootView.findViewById(R.id.txtImEndkey);
        tvKeyboardValue = rootView.findViewById(R.id.tv_keyboard_value);

        if (imDesc != null) {
            tvImName.setText(imDesc);
        }

        LinearLayout rowName = rootView.findViewById(R.id.row_name);
        LinearLayout rowVersion = rootView.findViewById(R.id.row_version);
        LinearLayout rowEndkey = rootView.findViewById(R.id.row_endkey);

        // Keyboard row click -> show picker
        LinearLayout rowKeyboard = rootView.findViewById(R.id.row_keyboard);
        rowKeyboard.setOnClickListener(v -> showKeyboardPicker());

        final boolean isRelated = "related".equals(tableCode);

        // 字根資料表 row click -> navigate to ManageImFragment (or ManageRelatedFragment for the synthetic 關聯字庫 row)
        LinearLayout rowManageTable = rootView.findViewById(R.id.row_manage_table);
        rowManageTable.setOnClickListener(v -> {
            Fragment parent = getParentFragment();
            if (parent instanceof TwoPaneHostFragment && tableCode != null) {
                if (isRelated) {
                    ((TwoPaneHostFragment) parent).navigateToDetail(
                            ManageRelatedFragment.newInstance(1));
                } else {
                    ((TwoPaneHostFragment) parent).navigateToDetail(
                            ManageImFragment.newInstance(1, tableCode));
                }
            }
        });

        // Apply related-row variations: hide sections that don't apply, retext labels
        if (isRelated) {
            View sectionKeyboard = rootView.findViewById(R.id.section_keyboard);
            View sectionOptions = rootView.findViewById(R.id.section_options);
            View dividerVersion = rootView.findViewById(R.id.divider_version);
            View dividerEndkey = rootView.findViewById(R.id.divider_endkey);
            View editNameIcon = rootView.findViewById(R.id.iv_edit_name);
            TextView tvSectionTableLabel = rootView.findViewById(R.id.tv_section_table_label);
            TextView tvManageTableLabel = rootView.findViewById(R.id.tv_manage_table_label);
            if (sectionKeyboard != null) sectionKeyboard.setVisibility(View.GONE);
            if (sectionOptions != null) sectionOptions.setVisibility(View.GONE);
            if (rowVersion != null) rowVersion.setVisibility(View.GONE);
            if (rowEndkey != null) rowEndkey.setVisibility(View.GONE);
            if (dividerVersion != null) dividerVersion.setVisibility(View.GONE);
            if (dividerEndkey != null) dividerEndkey.setVisibility(View.GONE);
            if (editNameIcon != null) editNameIcon.setVisibility(View.GONE);
            if (tvSectionTableLabel != null) tvSectionTableLabel.setText(R.string.im_detail_section_related);
            if (tvManageTableLabel != null) tvManageTableLabel.setText(R.string.im_detail_manage_related);
        }

        if (!isRelated) {
            if (rowName != null) {
                rowName.setClickable(true);
                rowName.setFocusable(true);
                applySelectableBackground(rowName);
                rowName.setOnClickListener(v -> showMetadataFieldEditor("name"));
            }
            if (rowVersion != null) {
                rowVersion.setClickable(true);
                rowVersion.setFocusable(true);
                applySelectableBackground(rowVersion);
                rowVersion.setOnClickListener(v -> showMetadataFieldEditor("version"));
            }
            if (rowEndkey != null) {
                rowEndkey.setClickable(true);
                rowEndkey.setFocusable(true);
                applySelectableBackground(rowEndkey);
                rowEndkey.setOnClickListener(v -> showMetadataFieldEditor(LIME.IM_LIME_ENDKEY));
            }
        }

        // 備份選項 switch - bound to SharedPreferences (skipped for related since options card is hidden)
        SwitchMaterial switchBackup = rootView.findViewById(R.id.switch_backup_on_delete);
        if (tableCode != null && !isRelated) {
            SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(requireContext());
            boolean backupPref = prefs.getBoolean("backup_on_delete_" + tableCode, true);
            switchBackup.setChecked(backupPref);
            switchBackup.setOnCheckedChangeListener((btn, checked) ->
                    PreferenceManager.getDefaultSharedPreferences(requireContext())
                            .edit()
                            .putBoolean("backup_on_delete_" + tableCode, checked)
                            .apply());
        }

        // Conditional sections based on tableCode
        SharedPreferences sp = PreferenceManager.getDefaultSharedPreferences(requireContext());

        if ("custom".equals(tableCode)) {
            // W-H / D-1: the number/symbol root toggles only affect a custom IM with NO imkeys
            // (imkeys-present acceptance is imkeys-driven and ignores the flags). Hide the section
            // when the custom IM ships imkeys so we don't show controls that do nothing.
            String customImkeys = (manageImController != null && manageImController.getSearchServer() != null)
                    ? manageImController.getSearchServer().getImConfig(tableCode, "imkeys") : null;
            boolean customHasImkeys = customImkeys != null && !customImkeys.isEmpty();
            rootView.findViewById(R.id.section_custom_mapping)
                    .setVisibility(customHasImkeys ? View.GONE : View.VISIBLE);
            if (!customHasImkeys) {
                SwitchMaterial sNum = rootView.findViewById(R.id.switchAcceptNumberIndex);
                SwitchMaterial sSym = rootView.findViewById(R.id.switchAcceptSymbolIndex);
                sNum.setChecked(sp.getBoolean("accept_number_index", false));
                sSym.setChecked(sp.getBoolean("accept_symbol_index", false));
                sNum.setOnCheckedChangeListener((b, c) ->
                        sp.edit().putBoolean("accept_number_index", c).apply());
                sSym.setOnCheckedChangeListener((b, c) ->
                        sp.edit().putBoolean("accept_symbol_index", c).apply());
            }
        }

        if ("array10".equals(tableCode)) {
            rootView.findViewById(R.id.section_array10).setVisibility(View.VISIBLE);
            // TODO §7 backport — spinner wiring for auto_commit (full array-adapter binding)
            Spinner spinnerAutoCommit = rootView.findViewById(R.id.spinnerAutoCommit);
            String[] autoCommitLabels = getResources().getStringArray(R.array.auto_commit_labels);
            String[] autoCommitValues = getResources().getStringArray(R.array.auto_commit_values);
            ArrayAdapter<String> autoCommitAdapter = new ArrayAdapter<>(requireContext(),
                    android.R.layout.simple_spinner_item, autoCommitLabels);
            autoCommitAdapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
            spinnerAutoCommit.setAdapter(autoCommitAdapter);
            String savedAutoCommit = sp.getString("auto_commit", "0");
            for (int i = 0; i < autoCommitValues.length; i++) {
                if (autoCommitValues[i].equals(savedAutoCommit)) {
                    spinnerAutoCommit.setSelection(i);
                    break;
                }
            }
            final String[] autoCommitValuesFinal = autoCommitValues;
            spinnerAutoCommit.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
                @Override
                public void onItemSelected(AdapterView<?> parent, View v, int pos, long id) {
                    sp.edit().putString("auto_commit", autoCommitValuesFinal[pos]).apply();
                }
                @Override public void onNothingSelected(AdapterView<?> parent) {}
            });
        }

        if ("phonetic".equals(tableCode)) {
            rootView.findViewById(R.id.section_phonetic).setVisibility(View.VISIBLE);
            // TODO §7 backport — spinner wiring for phonetic_keyboard_type
            spinnerPhonetic = rootView.findViewById(R.id.spinnerPhoneticType);
            String[] phoneticLabels = getResources().getStringArray(R.array.phonetic_keyboard_type);
            String[] phoneticValues = getResources().getStringArray(R.array.phonetic_keyboard_type_values);
            ArrayAdapter<String> phoneticAdapter = new ArrayAdapter<>(requireContext(),
                    android.R.layout.simple_spinner_item, phoneticLabels);
            phoneticAdapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
            spinnerPhonetic.setAdapter(phoneticAdapter);
            showStoredPhoneticType();
            final String[] phoneticValuesFinal = phoneticValues;
            spinnerPhonetic.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
                @Override
                public void onItemSelected(AdapterView<?> parent, View v, int pos, long id) {
                    String newType = phoneticValuesFinal[pos];
                    String oldType = LIMEPreferenceManager.phoneticKeyboardType(sp.getString("phonetic_keyboard_type", "standard"));
                    sp.edit().putString("phonetic_keyboard_type", newType).apply();
                    if (!newType.equals(oldType)) {
                        applyPhoneticKeyboardType(newType);
                    }
                }
                @Override public void onNothingSelected(AdapterView<?> parent) {}
            });
        }

        // 移除輸入法 button. LIME 7 has none on the page of 關聯字庫; LIME 6 has, to clear and reload it.
        MaterialButton btnRemove = rootView.findViewById(R.id.btn_remove_im);
        if (isRelated && BuildConfig.LIME7) {
            btnRemove.setVisibility(View.GONE);
        } else {
            btnRemove.setOnClickListener(v -> showRemoveConfirmDialog());
        }

        showVersionAndEndkey();
        showUpdate(rootView);

        // Share button (plain ImageButton overlaying toolbar — direct click handler)
        android.widget.ImageButton btnShare = rootView.findViewById(R.id.btn_im_share);
        if (btnShare != null) {
            btnShare.setClickable(true);
            btnShare.setFocusable(true);
            btnShare.bringToFront();
            btnShare.setOnClickListener(v -> showShareFormatDialog());
        }

        // Load async data
        loadRecordCount();
        loadCurrentKeyboard();

        return rootView;
    }

    /** The list of the layouts can change the stored type too. */
    private void showStoredPhoneticType() {
        if (spinnerPhonetic == null || !isAdded()) return;
        String stored = LIMEPreferenceManager.phoneticKeyboardType(PreferenceManager.getDefaultSharedPreferences(requireContext())
                .getString("phonetic_keyboard_type", "standard"));
        String[] values = getResources().getStringArray(R.array.phonetic_keyboard_type_values);
        for (int i = 0; i < values.length; i++) {
            if (values[i].equals(stored)) spinnerPhonetic.setSelection(i);
        }
    }

    /**
     * Apply a phonetic_keyboard_type change to the `im` table — mirrors the
     * LIMEPreference.onSharedPreferenceChanged logic so the soft-keyboard layout
     * follows the picker selection. Also refreshes the 鍵盤布局 row UI.
     */
    private void applyPhoneticKeyboardType(String newType) {
        final org.limeime.ui.controller.ManageImController ctrl = manageImController;
        if (ctrl == null) return;
        final org.limeime.SearchServer ss = ctrl.getSearchServer();
        if (ss == null) return;
        new Thread(() -> {
            try {
                org.limeime.data.Keyboard kb;
                switch (newType) {
                    case org.limeime.global.LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN:
                        kb = ss.getKeyboardConfig("phoneticet41");
                        break;
                    case org.limeime.global.LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26:
                        // #191: always the 5-row limenum English face; the 4-row
                        // LIME keyboard stays available via the keyboard picker.
                        kb = ss.getKeyboardConfig("limenum");
                        break;
                    case "eten26_symbol":
                        kb = ss.getKeyboardConfig("et26");
                        break;
                    case org.limeime.global.LIME.IM_PHONETIC_KEYBOARD_HSU:
                        kb = ss.getKeyboardConfig("limenum");
                        break;
                    case "hsu_symbol":
                        kb = ss.getKeyboardConfig(org.limeime.global.LIME.IM_PHONETIC_KEYBOARD_HSU);
                        break;
                    case org.limeime.global.LIME.IM_PHONETIC_STANDARD:
                    default:
                        kb = ss.getKeyboardConfig("phonetic");
                        break;
                }
                if (kb != null) {
                    ss.setIMKeyboard("phonetic", kb.getDesc(), kb.getCode());
                    final org.limeime.data.Keyboard kbFinal = kb;
                    if (activity != null) {
                        activity.runOnUiThread(() -> {
                            if (tvKeyboardValue != null) {
                                tvKeyboardValue.setText(kbFinal.getDesc());
                            }
                        });
                    }
                }
            } catch (Exception e) {
                android.util.Log.e("ImDetailFragment", "applyPhoneticKeyboardType failed", e);
            }
        }).start();
    }

    private void showShareFormatDialog() {
        if (tableCode == null) return;
        android.app.Activity act = requireActivity();
        if (!(act instanceof LIMESettings)) return;
        final org.limeime.ui.ShareManager shareManager = ((LIMESettings) act).getShareManager();
        if (shareManager == null) return;
        final boolean isRelated = LIME.DB_TABLE_RELATED.equals(tableCode);
        CharSequence[] items = isRelated
                ? new CharSequence[] {
                        getString(R.string.share_limedb_action),
                        getString(R.string.share_limedb_save_local)
                }
                : new CharSequence[] {
                        getString(R.string.share_lime_action),
                        getString(R.string.share_lime_save_local),
                        getString(R.string.share_limedb_action),
                        getString(R.string.share_limedb_save_local)
                };

        new android.app.AlertDialog.Builder(requireContext())
                .setTitle(isRelated ? R.string.share_dialog_related_title : R.string.share_dialog_title)
                .setItems(items, (d, which) -> {
                    if (isRelated) {
                        if (which == 0) shareManager.shareRelatedAsDatabase();
                        else shareManager.saveRelatedAsDatabase();
                    } else if (which == 0) {
                        shareManager.shareImAsText(tableCode);
                    } else if (which == 1) {
                        shareManager.saveImAsText(tableCode);
                    } else if (which == 2) {
                        shareManager.exportAndShareImTable(tableCode);
                    } else {
                        shareManager.saveImAsDatabase(tableCode);
                    }
                })
                .setNegativeButton(R.string.dialog_cancel, null)
                .show();
    }

    private void applySelectableBackground(View view) {
        if (view == null || activity == null) return;
        TypedValue outValue = new TypedValue();
        activity.getTheme().resolveAttribute(android.R.attr.selectableItemBackground, outValue, true);
        view.setBackgroundResource(outValue.resourceId);
    }

    private void showMetadataFieldEditor(String field) {
        if (activity == null || tableCode == null || "related".equals(tableCode)) return;
        final boolean editingName = "name".equals(field);
        final boolean editingVersion = "version".equals(field);
        final boolean editingEndkey = LIME.IM_LIME_ENDKEY.equals(field);
        if (!editingName && !editingVersion && !editingEndkey) return;

        LinearLayout form = new LinearLayout(activity);
        form.setOrientation(LinearLayout.VERTICAL);
        int padding = (int) (24 * getResources().getDisplayMetrics().density);
        form.setPadding(padding, 8, padding, 0);

        EditText valueInput = new EditText(activity);
        valueInput.setSingleLine(true);
        valueInput.setHint(editingName
                ? R.string.im_detail_label_name
                : (editingVersion ? R.string.im_detail_label_version : R.string.im_detail_label_endkey));
        valueInput.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        CharSequence currentText;
        if (editingName) {
            currentText = tvImName != null ? tvImName.getText() : "";
        } else if (editingVersion) {
            currentText = txtImVersion != null ? txtImVersion.getText() : "";
        } else {
            currentText = txtImEndkey != null ? txtImEndkey.getText() : "";
        }
        String currentValue = currentText == null ? "" : currentText.toString();
        valueInput.setText(!editingName && "-".equals(currentValue) ? "" : currentValue);
        form.addView(valueInput, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        AlertDialog dialog = new AlertDialog.Builder(activity)
                .setTitle(editingName
                        ? R.string.im_detail_edit_name_title
                        : (editingVersion ? R.string.im_detail_edit_version_title : R.string.im_detail_edit_endkey_title))
                .setView(form)
                .setNegativeButton(R.string.dialog_cancel, null)
                .setPositiveButton(R.string.manage_im_save, null)
                .create();
        dialog.setOnShowListener(d -> dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> {
            String editedValue = valueInput.getText() == null ? "" : valueInput.getText().toString().trim();
            if (editingName && editedValue.isEmpty()) {
                valueInput.setError(getString(R.string.im_detail_edit_metadata_empty_name));
                return;
            }

            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(false);
            final ManageImController ctrl = manageImController;
            final Activity act = activity;
            final String table = tableCode;
            new Thread(() -> {
                boolean saved = ctrl != null && ctrl.updateIMMetadataField(table, field, editedValue);
                if (act == null) return;
                act.runOnUiThread(() -> {
                    if (!isAdded() || activity == null) return;
                    dialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(true);
                    if (!saved) {
                        Toast.makeText(activity, R.string.im_detail_edit_metadata_failed, Toast.LENGTH_SHORT).show();
                        return;
                    }
                    if (editingName) {
                        imDesc = editedValue;
                        if (tvImName != null) tvImName.setText(editedValue);
                        if (tvHeading != null) tvHeading.setText(editedValue);
                    } else if (editingVersion && txtImVersion != null) {
                        txtImVersion.setText(editedValue.isEmpty() ? "-" : editedValue);
                    } else if (editingEndkey && txtImEndkey != null) {
                        txtImEndkey.setText(editedValue.isEmpty() ? "-" : editedValue);
                    }
                    refreshListPane();
                    dialog.dismiss();
                });
            }).start();
        }));
        dialog.show();
    }

    private void refreshListPane() {
        Fragment parent = getParentFragment();
        if (parent == null) return;
        Fragment listFragment = parent.getChildFragmentManager().findFragmentById(R.id.im_list_pane);
        if (listFragment instanceof ImListFragment) {
            ((ImListFragment) listFragment).refreshList();
        }
    }

    private void showVersionAndEndkey() {
        // Load version from IM metadata, retaining legacy SharedPreferences fallback.
        if (tableCode != null) {
            String version = "";
            String endkey = "";
            try {
                if (manageImController != null && manageImController.getSearchServer() != null) {
                    org.limeime.SearchServer searchServer = manageImController.getSearchServer();
                    version = searchServer.getImConfig(tableCode, "version");
                    endkey = searchServer.getImConfig(tableCode, LIME.IM_LIME_ENDKEY);
                }
            } catch (Exception ignored) {
                version = "";
                endkey = "";
            }
            if (version == null || version.isEmpty()) {
                android.content.SharedPreferences versionSp = androidx.preference.PreferenceManager.getDefaultSharedPreferences(requireContext());
                version = versionSp.getString(tableCode + "mapping_version", "");
            }
            if (version == null || version.isEmpty()) {
                try {
                    if (manageImController != null && manageImController.getSearchServer() != null) {
                        version = manageImController.getSearchServer().getImConfig(tableCode, "source");
                    }
                } catch (Exception ignored) {
                    version = "";
                }
            }
            if (version == null || version.isEmpty()) {
                try {
                    if (manageImController != null && manageImController.getSearchServer() != null) {
                        version = manageImController.getSearchServer().getImConfig(tableCode, "name");
                    }
                } catch (Exception ignored) {
                    version = "";
                }
            }
            if (version == null || version.isEmpty()) version = "-";
            if (txtImVersion != null) txtImVersion.setText(version);
            if (endkey == null || endkey.isEmpty()) endkey = "-";
            if (txtImEndkey != null) txtImEndkey.setText(endkey);
        }
    }

    /** An older table of LIME: the user can update it here. Without a tap, nothing changes. */
    private void showUpdate(View root) {
        View row = root.findViewById(R.id.row_update);
        SearchServer server = manageImController == null ? null : manageImController.getSearchServer();
        int update = server == null || tableCode == null ? SharedTables.NONE : server.updateOf(tableCode);
        row.setVisibility(update == SharedTables.NONE ? View.GONE : View.VISIBLE);
        if (update == SharedTables.NONE) return;
        String text = getString(R.string.im_update_available);
        if (update == SharedTables.OLDER_WITH_PHRASES) text += "\n" + getString(R.string.im_update_without_phrases);
        ((TextView) root.findViewById(R.id.tv_update)).setText(text);
        root.findViewById(R.id.btn_update).setOnClickListener(v -> {
            String url = ImInstallFragment.urlOf(tableCode);
            if (url == null || !(activity instanceof LIMESettings)) return;
            ((LIMESettings) activity).getSetupImController().updateTable(tableCode, url, () -> {
                if (!isAdded() || getView() == null) return;
                showVersionAndEndkey();
                showUpdate(getView());
                loadRecordCount();
                loadCurrentKeyboard();
            });
        });
    }

    private void loadRecordCount() {
        final ManageImController ctrl = manageImController;
        final Activity act = activity;
        final String table = tableCode;
        if (ctrl == null || table == null) return;

        new Thread(() -> {
            final int count = ctrl.countRecords(table);
            if (act == null) return;
            act.runOnUiThread(() -> {
                if (!isAdded() || activity == null || tvImRecords == null) return;
                tvImRecords.setText(String.valueOf(count));
            });
        }).start();
    }

    private void loadCurrentKeyboard() {
        final ManageImController ctrl = manageImController;
        final Activity act = activity;
        final String table = tableCode;
        if (ctrl == null || table == null) return;

        new Thread(() -> {
            final Keyboard kb = ctrl.getCurrentKeyboard(table);
            if (act == null) return;
            act.runOnUiThread(() -> {
                if (!isAdded() || activity == null || tvKeyboardValue == null) return;
                if (kb != null && kb.getDesc() != null && !kb.getDesc().isEmpty()) {
                    tvKeyboardValue.setText(kb.getDesc());
                } else {
                    tvKeyboardValue.setText(R.string.im_detail_keyboard_default);
                }
            });
        }).start();
    }

    private void showKeyboardPicker() {
        final ManageImController ctrl = manageImController;
        final Activity act = activity;
        if (ctrl == null || act == null || tableCode == null) return;

        new Thread(() -> {
            final List<Keyboard> keyboards = ctrl.getKeyboardList();
            final Keyboard current = ctrl.getCurrentKeyboard(tableCode);
            if (act == null) return;
            act.runOnUiThread(() -> {
                if (!isAdded() || activity == null) return;
                if (keyboards == null || keyboards.isEmpty()) return;

                String[] names = new String[keyboards.size()];
                int checkedIndex = -1;
                for (int i = 0; i < keyboards.size(); i++) {
                    Keyboard keyboard = keyboards.get(i);
                    names[i] = keyboard.getDesc();
                    if (current != null && keyboard.getCode().equals(current.getCode())) {
                        checkedIndex = i;
                    }
                }

                final String tbl = tableCode;
                new AlertDialog.Builder(activity)
                        .setTitle(R.string.im_detail_keyboard_picker_title)
                        .setSingleChoiceItems(names, checkedIndex, (dialog, which) -> {
                            Keyboard selected = keyboards.get(which);
                            if (tvKeyboardValue != null) {
                                tvKeyboardValue.setText(selected.getDesc());
                            }
                            new Thread(() -> {
                                ctrl.setIMKeyboard(tbl, selected);
                                act.runOnUiThread(this::showStoredPhoneticType);
                            }).start();
                            dialog.dismiss();
                        })
                        .setNegativeButton(android.R.string.cancel, null)
                        .show();
            });
        }).start();
    }

    private void showRemoveConfirmDialog() {
        if (activity == null) return;
        new AlertDialog.Builder(activity)
                .setMessage(R.string.im_detail_remove_confirm)
                .setPositiveButton(R.string.dialog_confirm, (dialog, which) -> {
                    if (manageImController != null && tableCode != null) {
                        boolean backupLearning = false;
                        View root = getView();
                        if (root != null) {
                            SwitchMaterial sw = root.findViewById(R.id.switch_backup_on_delete);
                            backupLearning = sw != null && sw.isChecked();
                        }
                        org.limeime.SearchServer ss = manageImController.getSearchServer();
                        final android.content.Context ctx = requireContext().getApplicationContext();
                        final org.limeime.ui.controller.ManageImController ctrl = manageImController;
                        final String tbl = tableCode;
                        final boolean keepLearned = backupLearning;
                        if (ss != null) {
                            android.util.Log.i("ImDetailFragment", "Remove confirm: tbl=" + tbl);
                            final Fragment parent = getParentFragment();
                            // Run DB ops on background, THEN pop on main thread so IM List sees fresh data
                            new Thread(() -> {
                                if (!ctrl.removeTable(tbl, keepLearned)) {
                                    new android.os.Handler(android.os.Looper.getMainLooper()).post(() ->
                                            android.widget.Toast.makeText(ctx, R.string.error_backup_user_records,
                                                    android.widget.Toast.LENGTH_LONG).show());
                                    return;
                                }
                                java.util.List<org.limeime.data.ImConfig> imList =
                                        ctrl.getImConfigFullNameList();
                                android.util.Log.i("ImDetailFragment", "After resetImConfig, list size=" + (imList==null?0:imList.size()));
                                new org.limeime.global.LIMEPreferenceManager(ctx)
                                        .syncIMActivatedState(imList);
                                if (parent != null && parent.getActivity() != null) {
                                    parent.getActivity().runOnUiThread(() -> {
                                        if (parent.isAdded()) {
                                            parent.getChildFragmentManager().popBackStack();
                                        }
                                    });
                                }
                            }).start();
                        } else {
                            Fragment parent = getParentFragment();
                            if (parent != null) {
                                parent.getChildFragmentManager().popBackStack();
                            }
                        }
                    } else {
                        android.widget.Toast.makeText(getContext(),
                                R.string.manage_im_error_no_controller,
                                android.widget.Toast.LENGTH_SHORT).show();
                    }
                })
                .setNegativeButton(R.string.dialog_cancel, null)
                .show();
    }

    @Override
    public void onDestroyView() {
        super.onDestroyView();
        activity = null;
        manageImController = null;
        tvImName = null;
        tvImRecords = null;
        txtImVersion = null;
        tvKeyboardValue = null;
        spinnerPhonetic = null;
        tvHeading = null;
    }
}
