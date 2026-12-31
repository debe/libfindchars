package org.knownhosts.libfindchars.examples;

import java.nio.charset.StandardCharsets;

import org.knownhosts.libfindchars.Engine;
import org.knownhosts.libfindchars.Matches;

/// Splits a small language into tokens, using only the positions of structural
/// characters.
public final class Tokens {

    public static void main(String[] args) {
        var engine = Engine.builder()
                .bytes("space", " ")
                .bytes("newline", "\n")
                .bytes("equals", "=")
                .bytes("semicolon", ";")
                .build();

        byte[] source = "let x = 42;\nlet é = x;\n".getBytes(StandardCharsets.UTF_8);
        int start = 0;
        for (var m : engine.find(source, new Matches())) {
            int position = (int) m.position();
            if (start < position) {
                System.out.println("word       "
                        + new String(source, start, position - start, StandardCharsets.UTF_8));
            }
            switch (engine.name(m.target())) {
                case "space", "newline" -> { }
                case String name -> System.out.println(name);
            }
            start = position + 1; // every target here is one byte long
        }
    }
}
