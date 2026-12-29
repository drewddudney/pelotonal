package app.homegym.bike;

import android.content.SharedPreferences;
import java.util.*;

/** Saved settings without a device. */
final class MemoryPrefs implements SharedPreferences {
    final Map<String, Object> all = new TreeMap<>();

    MemoryPrefs with(String key, Object value) { all.put(key, value); return this; }
    private Object get(String key, Object none) { return all.getOrDefault(key, none); }

    @Override public Map<String, ?> getAll() { return new TreeMap<>(all); }
    @Override public String getString(String key, String none) { return (String)get(key, none); }
    @SuppressWarnings("unchecked") @Override public Set<String> getStringSet(String key, Set<String> none) { return (Set<String>)get(key, none); }
    @Override public int getInt(String key, int none) { return (Integer)get(key, none); }
    @Override public long getLong(String key, long none) { return (Long)get(key, none); }
    @Override public float getFloat(String key, float none) { return (Float)get(key, none); }
    @Override public boolean getBoolean(String key, boolean none) { return (Boolean)get(key, none); }
    @Override public boolean contains(String key) { return all.containsKey(key); }
    @Override public void registerOnSharedPreferenceChangeListener(OnSharedPreferenceChangeListener listener) {}
    @Override public void unregisterOnSharedPreferenceChangeListener(OnSharedPreferenceChangeListener listener) {}

    @Override public Editor edit() {
        return new Editor() {
            private final Map<String, Object> put = new HashMap<>();
            private boolean clear;
            private Editor put(String key, Object value) { put.put(key, value); return this; }
            @Override public Editor putString(String key, String value) { return put(key, value); }
            @Override public Editor putStringSet(String key, Set<String> value) { return put(key, value); }
            @Override public Editor putInt(String key, int value) { return put(key, value); }
            @Override public Editor putLong(String key, long value) { return put(key, value); }
            @Override public Editor putFloat(String key, float value) { return put(key, value); }
            @Override public Editor putBoolean(String key, boolean value) { return put(key, value); }
            @Override public Editor remove(String key) { return put(key, null); }
            @Override public Editor clear() { clear = true; return this; }
            @Override public boolean commit() {
                if (clear) all.clear();
                put.forEach((key, value) -> { if (value == null) all.remove(key); else all.put(key, value); });
                return true;
            }
            @Override public void apply() { commit(); }
        };
    }
}
