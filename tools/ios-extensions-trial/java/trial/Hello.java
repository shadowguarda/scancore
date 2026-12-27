package trial;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** The small class of step 2: answers every line with what Java says of itself. */
public final class Hello {
    private static final Pattern ID = Pattern.compile("\"id\":\\s*(\\d+)");

    public static void main(String[] args) throws Exception {
        PrintStream out = new PrintStream(System.out, true, "UTF-8");
        BufferedReader in = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
        for (String line; (line = in.readLine()) != null; ) {
            Matcher id = ID.matcher(line);
            if (!id.find()) continue;
            // Some work, to compare speeds with.
            long begun = System.nanoTime();
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            for (int i = 0; i < 256; i++) digest.update(new byte[4096]);
            byte[] hash = digest.digest();
            long workMs = (System.nanoTime() - begun) / 1_000_000;
            Runtime runtime = Runtime.getRuntime();
            out.println("{\"id\":" + id.group(1) + ",\"result\":{\"java\":\"" + System.getProperty("java.version")
                + "\",\"vm\":\"" + System.getProperty("java.vm.name") + "\",\"mode\":\"" + System.getProperty("java.vm.info")
                + "\",\"os\":\"" + System.getProperty("os.name") + " " + System.getProperty("os.arch")
                + "\",\"modules\":" + ModuleLayer.boot().modules().size() + ",\"hash\":" + (hash[0] & 255)
                + ",\"sha256of1mbMs\":" + workMs
                + ",\"heapUsedKb\":" + (runtime.totalMemory() - runtime.freeMemory()) / 1024 + "}}");
        }
    }
}
