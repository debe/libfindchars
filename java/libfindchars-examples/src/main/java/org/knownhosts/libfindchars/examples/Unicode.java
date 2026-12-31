package org.knownhosts.libfindchars.examples;

import java.nio.charset.StandardCharsets;

import org.knownhosts.libfindchars.Engine;
import org.knownhosts.libfindchars.Matches;

/// Finds multi-byte characters. Positions are byte offsets in UTF-8, not
/// indexes into a `String`.
public final class Unicode {

    public static void main(String[] args) {
        var engine = Engine.builder()
                .character("euro", '€')
                .character("eacute", 'é')
                .character("grin", "😀") // a char is too small for it
                .range("digit", '0', '9')
                .build();

        byte[] text = "café 5€ 😀".getBytes(StandardCharsets.UTF_8);
        for (var m : engine.find(text, new Matches())) {
            System.out.printf("%2d  %s%n", m.position(), engine.name(m.target()));
        }
    }
}
