/*
 * Radix Sort LSD — versão SEQUENCIAL (Java) — v4
 *
 * Mesmo algoritmo da versão paralela v4-java (RadixSortParalelo), sem o
 * pool de threads e sem as barreiras:
 *   - o valor máximo é calculado junto com a contagem da primeira passada;
 *   - o vetor auxiliar é alocado em preparar(), fora da ordenação medida
 *     (o tempo aparece em TEMPO_PREPARO_S, como na versão paralela);
 *   - contagem, soma de prefixos exclusiva e distribuição estável em
 *     percurso direto, com troca de referências entre as passadas;
 *   - cópia única para o vetor original quando o número de passadas é ímpar.
 */
import java.util.Arrays;

public class RadixSortSequencial {

    public static final class RadixSortException extends Exception {
        private static final long serialVersionUID = 1L;
        public RadixSortException(String msg) { super(msg); }
    }

    private int[] buf;

    public void preparar(int n) throws RadixSortException {
        if (n <= 1) return;
        if (buf != null && buf.length == n) return;
        buf = null;
        try {
            buf = new int[n];
        } catch (OutOfMemoryError e) {
            throw new RadixSortException("Erro: falha ao alocar memória");
        }
    }

    /* Mesmos métodos auxiliares da versão paralela (RadixSortParalelo),
     * aplicados ao vetor inteiro: o código que o JIT compila é o mesmo. */
    private static int maximoEUnidades(int[] a, int ini, int fim, int[] cont) {
        int mx = 0;
        for (int i = ini; i < fim; i++) {
            final int v = a[i];
            if (v > mx) mx = v;
            cont[v % 10]++;
        }
        return mx;
    }

    private static void contar(int[] src, int ini, int fim, int e, int[] cont) {
        for (int i = ini; i < fim; i++) cont[(src[i] / e) % 10]++;
    }

    private static void distribuir(int[] src, int[] dst, int ini, int fim, int e, int[] pos) {
        for (int i = ini; i < fim; i++) {
            final int v = src[i];
            dst[pos[(v / e) % 10]++] = v;
        }
    }

    /** Ordena arr e devolve o número de passadas executadas. */
    public int ordenar(int[] arr) throws RadixSortException {
        final int n = arr.length;
        if (n <= 1) return 0;
        preparar(n);

        final int[] cont = new int[10];
        final int[] pos = new int[10];

        // máximo + contagem do dígito das unidades numa única leitura
        final int m = maximoEUnidades(arr, 0, n, cont);

        int[] src = arr, dst = buf;
        int p = 0;
        for (long exp = 1; m / exp > 0; exp *= 10) {
            final int e = (int) exp;

            if (p > 0) {                              // fase 1: contagem
                Arrays.fill(cont, 0);
                contar(src, 0, n, e, cont);
            }

            int acum = 0;                             // fase 2: prefixo exclusivo
            for (int d = 0; d < 10; d++) { pos[d] = acum; acum += cont[d]; }

            distribuir(src, dst, 0, n, e, pos);       // fase 3: distribuição estável

            final int[] tmp = src; src = dst; dst = tmp;
            p++;
        }
        if ((p & 1) == 1)
            System.arraycopy(buf, 0, arr, 0, n);
        return p;
    }
}
