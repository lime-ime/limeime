package org.limeime;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Set;
import java.util.TreeSet;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Collectors;
import java.util.stream.Stream;

/** C finds a native method by the names of its class and method, so R8 must not change them. Only a release build would show a missing rule. */
public class NativeNamesTest {
    private static final Pattern NATIVE = Pattern.compile("(?m)^[ \\t]*(?:(?:public|protected|private|static|final|synchronized)\\s+)*native\\s+[\\w.\\[\\]]+\\s+\\w+\\s*\\(");
    private static final Pattern RULE = Pattern.compile("(?m)^-keepclasseswithmembernames,includedescriptorclasses class (\\S+) \\{ native <methods>; \\}");

    @Test
    public void everyClassWithNativeMethodsKeepsItsNames() throws Exception {
        File app = new File("src/main/java").isDirectory() ? new File(".") : new File("app");
        Path java = new File(app, "src/main/java").toPath();
        List<Path> files;
        try (Stream<Path> all = Files.walk(java)) {
            files = all.filter(f -> f.toString().endsWith(".java")).collect(Collectors.toList());
        }
        Set<String> classes = new TreeSet<>();
        for (Path file : files) {
            if (!NATIVE.matcher(read(file)).find()) continue;
            String name = java.relativize(file).toString().replace(File.separatorChar, '.');
            classes.add(name.substring(0, name.length() - ".java".length()));
        }
        Set<String> kept = new TreeSet<>();
        Matcher rule = RULE.matcher(read(new File(app, "proguard-rules.pro").toPath()));
        while (rule.find()) kept.add(rule.group(1));
        assertTrue(classes.contains("org.limeime.core.LimeCore"));
        assertEquals(classes, kept);
    }

    private static String read(Path file) throws Exception {
        return new String(Files.readAllBytes(file), StandardCharsets.UTF_8);
    }
}
