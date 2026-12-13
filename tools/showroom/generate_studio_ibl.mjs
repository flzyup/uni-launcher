// Generate the exact RGBM assets from the renderer's existing fallback code.
// Requires Node.js and a JDK. Run from the repository root.
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFileSync } from 'node:child_process';

const source = readFileSync('app/android/app/src/main/java/xyz/i4o/uni/launcher/showroom/ShowroomRenderer.java', 'utf8');
function section(start, end) {
  const a = source.indexOf(start);
  const b = source.indexOf(end, a);
  if (a < 0 || b < 0) throw new Error(`Cannot find renderer method: ${start}`);
  return source.slice(a, b);
}
const methods = section('    private static synchronized void ensureStudioIblCache()',
                        '    private static int uploadRgbmBuffer(');
const math = section('    private static float lerp(', '    /** sRGB ARGB');
const java = `import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
public class GenerateStudioIbl {
  private static final int IBL_SHARP_W=512, IBL_SHARP_H=256;
  private static final int IBL_BLUR_W=64, IBL_BLUR_H=32;
  private static ByteBuffer cachedSharpRgbm, cachedBlurRgbm;
${methods}
${math}
  public static void main(String[] args) throws Exception {
    ensureStudioIblCache();
    byte[] sharp = new byte[cachedSharpRgbm.remaining()]; cachedSharpRgbm.get(sharp);
    byte[] blur = new byte[cachedBlurRgbm.remaining()]; cachedBlurRgbm.get(blur);
    Files.write(Path.of(args[0]), sharp); Files.write(Path.of(args[1]), blur);
  }
}`;
const dir = mkdtempSync(join(tmpdir(), 'uni-studio-ibl-'));
try {
  const file = join(dir, 'GenerateStudioIbl.java');
  writeFileSync(file, java);
  execFileSync('javac', [file], { stdio: 'inherit' });
  execFileSync('java', ['-cp', dir, 'GenerateStudioIbl',
    'app/android/app/src/main/assets/showroom/studio-sharp.rgbm',
    'app/android/app/src/main/assets/showroom/studio-blur.rgbm'], { stdio: 'inherit' });
} finally {
  rmSync(dir, { recursive: true, force: true });
}
