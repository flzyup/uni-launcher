package xyz.i4o.uni.launcher.core;

import org.junit.Test;
import static org.junit.Assert.*;

public class VehicleIdentityTest {
    @Test
    public void mapsLynkCoAndGeelyPlatformCodes() {
        VehicleIdentity.Info lynk05 = VehicleIdentity.resolve("DCY11", "DCY11", "", "", "Android", "Google", "sdk_gphone_x86_64");
        assertEquals("LYNK & CO", lynk05.brand);
        assertEquals("05", lynk05.model);
        assertEquals("LYNK & CO / 05", lynk05.displayName);

        VehicleIdentity.Info lynk01 = VehicleIdentity.resolve("CX20A", "CX11_20A", "", "", "", "", "");
        assertEquals("LYNK & CO", lynk01.brand);
        assertEquals("01", lynk01.model);
        assertEquals("LYNK & CO / 01", lynk01.displayName);

        VehicleIdentity.Info lynk03 = VehicleIdentity.resolve("", "CS11", "", "", "", "", "");
        assertEquals("LYNK & CO / 03", lynk03.displayName);

        VehicleIdentity.Info geely = VehicleIdentity.resolve("KX11", "", "", "", "", "", "");
        assertEquals("GEELY", geely.brand);
        assertEquals("星越L", geely.model);
        assertEquals("GEELY / 星越L", geely.displayName);

        VehicleIdentity.Info zeekr = VehicleIdentity.resolve("DC1E", "", "", "", "", "", "");
        assertEquals("ZEEKR / 001", zeekr.displayName);
    }

    @Test
    public void usesCarInfoManufacturerAndModelWhenCodeUnknown() {
        VehicleIdentity.Info info = VehicleIdentity.resolve("", "", "领克", "09 EM-P", "", "", "");
        assertEquals("LYNK & CO", info.brand);
        assertEquals("09 EM-P", info.model);
        assertEquals("LYNK & CO / 09 EM-P", info.displayName);
    }

    @Test
    public void ignoresGenericEmulatorMetadata() {
        VehicleIdentity.Info emu = VehicleIdentity.resolve("UNKNOWN", "", "unknown", "generic_x86_64", "Android", "Google", "sdk_car_x86_64");
        assertFalse(emu.isKnown());
        assertEquals("", emu.displayName);
    }

    @Test
    public void usesE03OperatorNameWithVehicleCode() {
        VehicleIdentity.Info e03 = VehicleIdentity.resolve("02701L", "DHU701L", "", "", "LYNKCO", "Dolphin_D3", "telechips", "Lynk & Co");
        assertEquals("LYNK & CO", e03.brand);
        assertEquals("02701L", e03.model);
        assertEquals("LYNK & CO / 02701L", e03.displayName);
        assertEquals("DHU701L", e03.projectCode);
    }
}
