package xyz.i4o.uni.launcher.integration;

import java.lang.reflect.Method;
import java.util.Arrays;
import java.util.Comparator;
import java.util.Locale;
import org.json.JSONObject;

/** Bounded, read-only diagnostic candidates; none is a confirmed lamp state. */
final class OfficialLightingProbe {
    private OfficialLightingProbe() {}

    static JSONObject read(Object signals) {
        JSONObject output = new JSONObject();
        if (signals == null) return output;
        Method[] methods = signals.getClass().getMethods();
        Arrays.sort(methods, Comparator.comparing(Method::getName));
        int count = 0;
        for (Method method : methods) {
            String name = method.getName();
            String lower = name.toLowerCase(Locale.ROOT);
            if (method.getParameterTypes().length != 0 || !lower.startsWith("getpa")) continue;
            if (!(lower.startsWith("getpahl") || lower.startsWith("getpabl")
                    || lower.contains("headlamp") || lower.contains("taillamp")
                    || lower.contains("headlight") || lower.contains("taillight")
                    || lower.contains("beam"))) continue;
            if (++count > 64) break;
            try {
                Object result = method.invoke(signals);
                JSONObject sample = new JSONObject();
                if (result != null) {
                    for (String key : new String[]{"availability", "data", "status", "format"}) {
                        try {
                            Object value = result.getClass().getField(key).get(result);
                            if (value instanceof Number || value instanceof Boolean || value instanceof String)
                                sample.put(key, value);
                            else if (value instanceof Enum<?>) sample.put(key, ((Enum<?>) value).name());
                        } catch (ReflectiveOperationException ignored) {}
                    }
                }
                output.put(name, sample);
            } catch (Exception | LinkageError error) {
                try { output.put(name, new JSONObject().put("error", error.getClass().getSimpleName())); }
                catch (Exception ignored) {}
            }
        }
        return output;
    }
}
