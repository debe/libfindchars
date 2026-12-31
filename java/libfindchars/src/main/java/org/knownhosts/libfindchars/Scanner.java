package org.knownhosts.libfindchars;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.lang.classfile.ClassFile;
import java.lang.classfile.ClassTransform;
import java.lang.classfile.Opcode;
import java.lang.classfile.instruction.InvokeInstruction;
import java.lang.constant.ConstantDescs;
import java.lang.constant.DirectMethodHandleDesc;
import java.lang.constant.DynamicCallSiteDesc;
import java.lang.constant.MethodHandleDesc;
import java.lang.constant.MethodTypeDesc;
import java.lang.foreign.MemorySegment;
import java.lang.invoke.CallSite;
import java.lang.invoke.ConstantCallSite;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;

/// The scan of one engine.
interface Scanner {

    void find(MemorySegment data, Matches matches);

    /// Loads a copy of [ScanLoop] for one plan, so that the JIT compiler can
    /// specialize it.
    static Scanner of(ScanPlan plan) {
        try {
            var copy = MethodHandles.lookup()
                    .defineHiddenClassWithClassData(Bytecode.SCAN_LOOP, plan, true)
                    .lookupClass();
            return (Scanner) copy.getDeclaredConstructor().newInstance();
        } catch (ReflectiveOperationException e) {
            throw new IllegalStateException("cannot load the scan loop", e);
        }
    }

    /// Links a call within [ScanLoop] to the method it names.
    static CallSite link(MethodHandles.Lookup caller, String name, MethodType type)
            throws ReflectiveOperationException {
        return new ConstantCallSite(caller.findStatic(caller.lookupClass(), name, type));
    }

    /// The compiled [ScanLoop], in which each `invokestatic` of an own method is
    /// replaced by an `invokedynamic` that calls the same method.
    ///
    /// The JIT compiler C2 stops inlining ordinary calls when a compilation gets
    /// large, and must then allocate every vector passed to or returned from a
    /// method. This makes a scan several times slower. Calls through constant
    /// method handles are exempt from that limit.
    final class Bytecode {

        private static final byte[] SCAN_LOOP = read();

        private Bytecode() {
        }

        private static byte[] read() {
            try (var in = Scanner.class.getResourceAsStream("ScanLoop.class")) {
                var classFile = ClassFile.of();
                var model = classFile.parse(in.readAllBytes());
                var self = model.thisClass().asSymbol();
                var link = MethodHandleDesc.ofMethod(DirectMethodHandleDesc.Kind.INTERFACE_STATIC,
                        Scanner.class.describeConstable().orElseThrow(), "link",
                        MethodTypeDesc.of(ConstantDescs.CD_CallSite,
                                ConstantDescs.CD_MethodHandles_Lookup, ConstantDescs.CD_String,
                                ConstantDescs.CD_MethodType));
                return classFile.transformClass(model, ClassTransform.transformingMethodBodies(
                        (code, element) -> {
                            if (element instanceof InvokeInstruction call
                                    && call.owner().asSymbol().equals(self)
                                    && call.opcode() == Opcode.INVOKESTATIC) {
                                code.invokedynamic(DynamicCallSiteDesc.of(link,
                                        call.name().stringValue(), call.typeSymbol()));
                            } else {
                                code.with(element);
                            }
                        }));
            } catch (IOException e) {
                throw new UncheckedIOException(e);
            }
        }
    }
}
