package xyz.i4o.uni.launcher.integration;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import org.junit.Test;

public class OfficialGearReaderTest {
    @Test public void mapsOnlyConfirmedAndroidGearEnums() {
        assertEquals("N", OfficialGearReader.gearName(1));
        assertEquals("R", OfficialGearReader.gearName(2));
        assertEquals("P", OfficialGearReader.gearName(4));
        assertEquals("D", OfficialGearReader.gearName(8));
        assertNull(OfficialGearReader.gearName(0));
        assertNull(OfficialGearReader.gearName(16));
        assertNull(OfficialGearReader.gearName(255));
    }
}
