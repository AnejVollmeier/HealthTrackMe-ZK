// Export adapter only: all MCC values come from the unmodified detekt 1.23.8 API.
// Needed because stock CyclomaticComplexMethod does not recurse into local functions.
import java.nio.file.*;
import java.io.*;
import java.util.*;
import org.jetbrains.kotlin.cli.jvm.compiler.*;
import org.jetbrains.kotlin.config.CompilerConfiguration;
import org.jetbrains.kotlin.psi.*;
import org.jetbrains.kotlin.com.intellij.openapi.util.Disposer;
import org.jetbrains.kotlin.com.intellij.psi.util.PsiTreeUtil;
import org.jetbrains.kotlin.com.intellij.psi.PsiErrorElement;
import org.jetbrains.kotlin.com.intellij.psi.PsiElement;
import io.github.detekt.metrics.CyclomaticComplexity;
import io.github.detekt.metrics.processors.*;

public class DetektExport {
    static String q(Object value) { return "\"" + String.valueOf(value).replace("\"", "\"\"") + "\""; }
    static int line(String text, int offset) { return 1 + (int)text.substring(0, offset).chars().filter(c -> c == '\n').count(); }
    static String owner(PsiElement e) {
        List<String> names = new ArrayList<>();
        for (PsiElement p = e.getParent(); p != null; p = p.getParent()) {
            if (p instanceof KtClassOrObject c) names.add(c.getName() == null ? "<anonymous>" : c.getName());
            if (p instanceof KtNamedFunction f) names.add("<local:" + f.getName() + ">");
        }
        Collections.reverse(names);
        return String.join(".", names);
    }
    public static void main(String[] args) throws Exception {
        Path root = Path.of(args[0]).toAbsolutePath().normalize();
        Path output = Path.of(args[1]);
        var disposable = Disposer.newDisposable("detekt-metric-export");
        var environment = KotlinCoreEnvironment.createForProduction(disposable, new CompilerConfiguration(), EnvironmentConfigFiles.JVM_CONFIG_FILES);
        var factory = new KtPsiFactory(environment.getProject(), false);
        int files = 0, functions = 0, errors = 0;
        try (var rows = Files.newBufferedWriter(output);
             var declarations = Files.newBufferedWriter(Path.of(args[2]));
             var sizes = Files.newBufferedWriter(Path.of(args[3]));
             var paths = Files.walk(root)) {
            rows.write("file,package,owner,name,parameters,line,end_line,has_body,local,detekt_mcc,status\n");
            declarations.write("file,kind,owner,name,line\n");
            sizes.write("file,loc,sloc,lloc\n");
            for (Path path : paths.filter(p -> p.toString().endsWith(".kt")).sorted().toList()) {
                files++;
                // PSI expects normalized line separators, as the CLI's input loader supplies.
                String text = Files.readString(path).replace("\r\n", "\n").replace('\r', '\n');
                if (text.startsWith("\ufeff")) text = text.substring(1);
                var file = factory.createFile(path.getFileName().toString(), text);
                String relative = root.relativize(path).toString().replace('\\', '/');
                new LOCVisitor().visitKtFile(file);
                new SLOCVisitor().visitKtFile(file);
                new LLOCVisitor().visitKtFile(file);
                sizes.write(String.join(",", q(relative), q(file.getUserData(ProjectLOCProcessorKt.getLinesKey())),
                    q(file.getUserData(ProjectSLOCProcessorKt.getSourceLinesKey())), q(file.getUserData(ProjectLLOCProcessorKt.getLogicalLinesKey()))) + "\n");
                var parseErrors = PsiTreeUtil.findChildrenOfType(file, PsiErrorElement.class);
                for (var error : parseErrors) {
                    errors++;
                    System.err.println(relative + ":" + line(text, error.getTextOffset()) + ": " + error.getErrorDescription());
                }
                for (var f : PsiTreeUtil.findChildrenOfType(file, KtNamedFunction.class)) {
                    functions++;
                    // This is the official algorithm, including its anonymous-object limitation.
                    int mcc = CyclomaticComplexity.Companion.calculate(f, null);
                    boolean anonymous = PsiTreeUtil.getParentOfType(f, KtObjectLiteralExpression.class) != null;
                    String status = !f.hasBody() ? "declaration_only" : anonymous ? "anonymous_object_not_supported_by_detekt" : "measured";
                    rows.write(String.join(",", q(relative), q(file.getPackageFqName().asString()), q(owner(f)), q(f.getName()),
                        q(f.getValueParameterList() == null ? "" : f.getValueParameterList().getText().replaceAll("\\s+", " ")),
                        q(line(text, f.getTextOffset())), q(line(text, f.getTextRange().getEndOffset())),
                        q(f.hasBody()), q(f.isLocal()), q(mcc), q(status)) + "\n");
                }
                // Inventory only: no new complexity formula for accessors/constructors/init blocks.
                for (var d : PsiTreeUtil.findChildrenOfType(file, KtDeclaration.class)) {
                    String kind = d instanceof KtClassOrObject ? "class_or_object" : d instanceof KtPropertyAccessor ? "accessor" :
                        d instanceof KtConstructor ? "constructor" : d instanceof KtClassInitializer ? "initializer" : "";
                    if (!kind.isEmpty()) declarations.write(String.join(",", q(relative), q(kind), q(owner(d)),
                        q(d instanceof KtNamedDeclaration n ? n.getName() : ""), q(line(text, d.getTextOffset()))) + "\n");
                }
            }
        } finally { Disposer.dispose(disposable); }
        System.out.println("files=" + files + "; named_functions=" + functions + "; parse_errors=" + errors);
        if (errors > 0) System.exit(2);
    }
}
