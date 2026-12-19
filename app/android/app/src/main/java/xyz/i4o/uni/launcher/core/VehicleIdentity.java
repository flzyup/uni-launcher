package xyz.i4o.uni.launcher.core;

import java.util.Locale;

/**
 * Resolves human-readable vehicle brand and model from OEM platform codes,
 * CarInfoManager fields, or Android Build metadata. Pure Java (JVM testable).
 */
public final class VehicleIdentity {
    public static final class Info {
        public final String brand;
        public final String model;
        public final String vehicleType;
        public final String projectCode;
        public final String displayName;

        public Info(String brand, String model, String vehicleType, String projectCode, String displayName) {
            this.brand = brand == null ? "" : brand;
            this.model = model == null ? "" : model;
            this.vehicleType = vehicleType == null ? "" : vehicleType;
            this.projectCode = projectCode == null ? "" : projectCode;
            this.displayName = displayName == null ? "" : displayName;
        }

        public boolean isKnown() {
            return !displayName.isEmpty();
        }
    }

    private VehicleIdentity() {}

    public static Info resolve(
            String vehicleType,
            String projectCode,
            String carManufacturer,
            String carModel,
            String buildBrand,
            String buildManufacturer,
            String buildModel) {
        return resolve(vehicleType, projectCode, carManufacturer, carModel, "",
                buildBrand, buildManufacturer, buildModel);
    }

    public static Info resolve(
            String vehicleType,
            String projectCode,
            String carManufacturer,
            String carModel,
            String operatorName,
            String buildBrand,
            String buildManufacturer,
            String buildModel) {
        String vt = clean(vehicleType);
        String pc = clean(projectCode);

        // 1. Authoritative OEM platform/project codes (ECARX / Lynk & Co / Geely / Zeekr)
        String[] mapped = mapPlatformCode(vt);
        if (mapped == null) mapped = mapPlatformCode(pc);
        if (mapped == null) mapped = mapPlatformCode(clean(carModel));
        if (mapped != null) {
            return new Info(mapped[0], mapped[1], vt, pc, formatDisplay(mapped[0], mapped[1]));
        }

        // 2. Android Automotive CarInfoManager / AdaptAPI ICarInfo manufacturer + model
        String brand = normalizeBrand(carManufacturer);
        if (brand.isEmpty()) brand = normalizeBrand(operatorName);
        String model = cleanValue(carModel);
        if (!brand.isEmpty() && model.isEmpty()) {
            String rawCode = !vt.isEmpty() && !isGeneric(vt) ? vt : (!pc.isEmpty() && !isGeneric(pc) ? pc : "");
            model = rawCode;
        }
        if (!brand.isEmpty() || !model.isEmpty()) {
            return new Info(brand, model, vt, pc, formatDisplay(brand, model));
        }

        // 3. Non-generic vehicleType or projectCode reported by Device API
        String rawCode = !vt.isEmpty() && !isGeneric(vt) ? vt : (!pc.isEmpty() && !isGeneric(pc) ? pc : "");
        if (!rawCode.isEmpty()) {
            return new Info("", rawCode, vt, pc, rawCode);
        }

        // 4. Non-generic Android Build brand/manufacturer + model fallback
        String fallbackBrand = normalizeBrand(buildBrand);
        if (fallbackBrand.isEmpty()) fallbackBrand = normalizeBrand(buildManufacturer);
        String fallbackModel = cleanValue(buildModel);
        if (!fallbackBrand.isEmpty() || !fallbackModel.isEmpty()) {
            return new Info(fallbackBrand, fallbackModel, vt, pc, formatDisplay(fallbackBrand, fallbackModel));
        }

        return new Info("", "", vt, pc, "");
    }

    private static String[] mapPlatformCode(String raw) {
        if (raw == null || raw.isEmpty()) return null;
        String u = raw.toUpperCase(Locale.US).trim();

        // Lynk & Co
        if (u.startsWith("DCY11") || u.contains("LYNK") && u.contains("05")) {
            return new String[]{"LYNK & CO", "05"};
        }
        if (u.startsWith("CX11") || u.startsWith("CX20") || u.startsWith("CX21")) {
            return new String[]{"LYNK & CO", "01"};
        }
        if (u.startsWith("CC11")) {
            return new String[]{"LYNK & CO", "02"};
        }
        if (u.startsWith("CS11")) {
            return new String[]{"LYNK & CO", "03"};
        }
        if (u.startsWith("BX11") || u.equals("B11")) {
            return new String[]{"LYNK & CO", "06"};
        }
        if (u.startsWith("CS21") || u.startsWith("E335")) {
            return new String[]{"LYNK & CO", "07"};
        }
        if (u.startsWith("DX11")) {
            return new String[]{"LYNK & CO", "08"};
        }
        if (u.startsWith("EX11")) {
            return new String[]{"LYNK & CO", "09"};
        }
        if (u.startsWith("E371") || u.equals("Z10")) {
            return new String[]{"LYNK & CO", "Z10"};
        }
        if (u.equals("Z20")) {
            return new String[]{"LYNK & CO", "Z20"};
        }

        // Geely
        if (u.startsWith("KX11")) return new String[]{"GEELY", "星越L"};
        if (u.startsWith("FS11")) return new String[]{"GEELY", "星瑞"};
        if (u.startsWith("FX11")) return new String[]{"GEELY", "博越L"};
        if (u.startsWith("FY11")) return new String[]{"GEELY", "星越"};
        if (u.startsWith("SX11")) return new String[]{"GEELY", "缤越"};
        if (u.startsWith("NL-3") || u.startsWith("NL3")) return new String[]{"GEELY", "博越"};

        // Zeekr
        if (u.startsWith("DC1E")) return new String[]{"ZEEKR", "001"};
        if (u.startsWith("EF1E")) return new String[]{"ZEEKR", "009"};
        if (u.startsWith("BX1E")) return new String[]{"ZEEKR", "X"};
        if (u.startsWith("CS1E")) return new String[]{"ZEEKR", "007"};

        return null;
    }

    private static String normalizeBrand(String raw) {
        String cleaned = cleanValue(raw);
        if (cleaned.isEmpty()) return "";
        String u = cleaned.toUpperCase(Locale.US);
        if (u.contains("LYNK") || cleaned.contains("领克")) return "LYNK & CO";
        if (u.contains("GEELY") || cleaned.contains("吉利")) return "GEELY";
        if (u.contains("ZEEKR") || cleaned.contains("极氪")) return "ZEEKR";
        if (u.contains("VOLVO") || cleaned.contains("沃尔沃")) return "VOLVO";
        if (u.contains("POLESTAR") || cleaned.contains("极星")) return "POLESTAR";
        if (u.contains("SMART")) return "SMART";
        if (u.contains("LOTUS") || cleaned.contains("路特斯")) return "LOTUS";
        return cleaned;
    }

    private static String formatDisplay(String brand, String model) {
        if (brand.isEmpty()) return model;
        if (model.isEmpty()) return brand;
        if (model.toUpperCase(Locale.US).startsWith(brand.toUpperCase(Locale.US))) {
            return model;
        }
        return brand + " / " + model;
    }

    private static String clean(String value) {
        if (value == null) return "";
        return value.replace('\r', ' ').replace('\n', ' ').trim();
    }

    private static String cleanValue(String value) {
        String v = clean(value);
        return isGeneric(v) ? "" : v;
    }

    private static boolean isGeneric(String value) {
        if (value.isEmpty()) return true;
        String l = value.toLowerCase(Locale.US);
        return "unknown".equals(l)
                || "null".equals(l)
                || "default".equals(l)
                || "none".equals(l)
                || "n/a".equals(l)
                || "android".equals(l)
                || "google".equals(l)
                || "aosp".equals(l)
                || "generic".equals(l)
                || "ecarx".equals(l)
                || "supply_code".equals(l)
                || "project_code".equals(l)
                || "vehicle_type_unknown".equals(l)
                || l.startsWith("sdk_gphone")
                || l.startsWith("sdk_car")
                || l.startsWith("aosp_")
                || l.startsWith("generic_")
                || l.contains("emulator")
                || l.contains("goldfish")
                || l.contains("ranchu");
    }
}
