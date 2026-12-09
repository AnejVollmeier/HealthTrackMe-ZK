// Metadata export only. Does not calculate or alter CKJM metrics.
import java.nio.file.*;
import java.io.*;
import org.apache.bcel.classfile.*;
import org.apache.bcel.generic.MethodGen;
import org.apache.bcel.generic.ConstantPoolGen;

public class BytecodeInventory {
    static String q(Object value) { return "\"" + String.valueOf(value).replace("\"", "\"\"") + "\""; }
    public static void main(String[] args) throws Exception {
        Path root = Path.of(args[0]);
        try (var classes = Files.newBufferedWriter(Path.of(args[1]));
             var methods = Files.newBufferedWriter(Path.of(args[2]));
             var paths = Files.walk(root)) {
            classes.write("class,source_file,major,synthetic,interface,enum,method_count\n");
            methods.write("class,source_file,name,descriptor,synthetic,bridge,abstract,first_line,last_line,ckjm_signature\n");
            for (Path path : paths.filter(p -> p.toString().endsWith(".class")).sorted().toList()) {
                JavaClass c = new ClassParser(path.toString()).parse();
                classes.write(String.join(",", q(c.getClassName()), q(c.getSourceFileName()), q(c.getMajor()), q(c.isSynthetic()),
                    q(c.isInterface()), q(c.isEnum()), q(c.getMethods().length)) + "\n");
                for (Method m : c.getMethods()) {
                    MethodGen mg = new MethodGen(m, c.getClassName(), new ConstantPoolGen(c.getConstantPool()));
                    int min = Integer.MAX_VALUE, max = -1;
                    if (m.getLineNumberTable() != null) for (LineNumber ln : m.getLineNumberTable().getLineNumberTable()) {
                        min = Math.min(min, ln.getLineNumber()); max = Math.max(max, ln.getLineNumber());
                    }
                    methods.write(String.join(",", q(c.getClassName()), q(c.getSourceFileName()), q(m.getName()), q(m.getSignature()),
                        q(m.isSynthetic()), q((m.getAccessFlags() & 0x40) != 0), q(m.isAbstract()), q(min == Integer.MAX_VALUE ? "" : min), q(max < 0 ? "" : max),
                        q(Utility.methodSignatureToString(m.getSignature(), m.getName(), Utility.accessToString(m.getAccessFlags()), true, mg.getLocalVariableTable(mg.getConstantPool())).split("\n")[0].replace('<', '_').replace('>', '_'))) + "\n");
                }
            }
        }
    }
}
