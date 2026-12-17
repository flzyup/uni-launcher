package xyz.i4o.uni.launcher.integration;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertTrue;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

import org.junit.Test;

public class LanTransferDiagnosticsTest {
    @Test public void emptyOrUnreadableZipReturnsErrorBeforeDownloadHeaders() throws IOException {
        assertDownloadError(null);
        assertDownloadError(new ByteArrayInputStream(new byte[0]));
        assertDownloadError(new InputStream() {
            @Override public int read() throws IOException {
                throw new IOException("read failed");
            }
        });
    }

    private static void assertDownloadError(InputStream body) throws IOException {
        ByteArrayOutputStream response = new ByteArrayOutputStream();
        LanTransfer.streamDiagnosticsDownload(response, body, "uni-logs.zip", 4);
        assertTrue(response.toString("UTF-8").startsWith("HTTP/1.1 500 Internal Server Error\r\n"));
    }

    @Test public void downloadSendsExactlyTheDeclaredBytes() throws IOException {
        byte[] bytes = {80, 75, 3, 4, 0};
        ByteArrayOutputStream response = new ByteArrayOutputStream();
        LanTransfer.streamDiagnosticsDownload(response, new ByteArrayInputStream(bytes), "uni-logs.zip", 4);
        String[] parts = response.toString("ISO-8859-1").split("\r\n\r\n", 2);
        assertTrue(parts[0].startsWith("HTTP/1.1 200 OK\r\n"));
        assertTrue(parts[0].contains("\r\nContent-Length: 4"));
        assertArrayEquals(new byte[]{80, 75, 3, 4}, parts[1].getBytes(StandardCharsets.ISO_8859_1));
    }
}
