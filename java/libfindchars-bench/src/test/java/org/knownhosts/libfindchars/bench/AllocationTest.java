package org.knownhosts.libfindchars.bench;

import static org.junit.jupiter.api.Assertions.assertTrue;

import java.lang.management.ManagementFactory;

import com.sun.management.ThreadMXBean;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.knownhosts.libfindchars.Engine;
import org.knownhosts.libfindchars.Matches;

/// PERF-008: once compiled, a scan into warm storage does not allocate.
///
/// This holds only while the JIT compiler keeps every vector in a register, so
/// it also guards the speed of the scan loop. It uses the vector size of the CPU;
/// larger ones are emulated and allocate.
class AllocationTest {

    @ParameterizedTest
    @ValueSource(strings = {"", "é", "é™", "éèñ", "é™ñ😀", "éèñ™€…ßøå😀"})
    void perf008NoAllocationWhenWarm(String characters) {
        var builder = Engine.builder().bytes("comma", ",").bytes("quote", "\"")
                .suppressQuoted("quote").range("digit", '0', '9');
        characters.codePoints().forEach(c -> builder.character(Character.toString(c), c));
        var engine = builder.build();
        byte[] data = ("a,ä1\"x,\"," + characters).repeat(50_000).getBytes();
        var matches = new Matches();
        var threads = (ThreadMXBean) ManagementFactory.getThreadMXBean();
        long least = Long.MAX_VALUE;
        for (int i = 0; i < 500 && least > 1_000; i++) {
            long before = threads.getCurrentThreadAllocatedBytes();
            engine.find(data, matches);
            least = Math.min(least, threads.getCurrentThreadAllocatedBytes() - before);
        }
        // One vector per chunk would be several hundred kilobytes.
        assertTrue(least <= 1_000, engine + " allocated " + least + " bytes");
    }
}
