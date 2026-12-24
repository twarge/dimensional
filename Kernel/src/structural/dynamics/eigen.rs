// SPDX-License-Identifier: Apache-2.0

//! Small dense pieces the modes are found with: the eigenvalues of a symmetric matrix, and the
//! sums over long vectors that make the small matrices, spread over threads.

/// The eigenvalues of the symmetric n × n matrix `a`, row by row, least first, and their unit
/// eigenvectors as the columns of the n × n matrix given back, by Jacobi's rotations: slow for
/// large matrices, exact to rounding for the few dozen rows the modes need.
pub(crate) fn symmetric(a: &[f64], n: usize) -> (Vec<f64>, Vec<f64>) {
    let mut a = a.to_vec();
    let mut v = vec![0.0; n * n];
    for i in 0..n {
        v[i * n + i] = 1.0;
    }
    let whole: f64 = a.iter().map(|x| x * x).sum();
    for _ in 0..100 {
        let off: f64 = (0..n).flat_map(|i| (0..n).filter(move |&j| j != i).map(move |j| (i, j))).map(|(i, j)| a[i * n + j].powi(2)).sum();
        if !(off > 1e-30 * whole) {
            break;
        }
        for p in 0..n {
            for q in p + 1..n {
                let apq = a[p * n + q];
                if apq == 0.0 || apq.abs() < 1e-300 {
                    continue;
                }
                let theta = (a[q * n + q] - a[p * n + p]) / (2.0 * apq);
                let t = if theta.abs() > 1e150 {
                    0.5 / theta
                } else {
                    theta.signum() / (theta.abs() + (theta * theta + 1.0).sqrt())
                };
                let t = if theta == 0.0 { 1.0 } else { t };
                let c = 1.0 / (t * t + 1.0).sqrt();
                let s = t * c;
                for k in 0..n {
                    let (kp, kq) = (a[k * n + p], a[k * n + q]);
                    a[k * n + p] = c * kp - s * kq;
                    a[k * n + q] = s * kp + c * kq;
                }
                for k in 0..n {
                    let (pk, qk) = (a[p * n + k], a[q * n + k]);
                    a[p * n + k] = c * pk - s * qk;
                    a[q * n + k] = s * pk + c * qk;
                }
                for k in 0..n {
                    let (kp, kq) = (v[k * n + p], v[k * n + q]);
                    v[k * n + p] = c * kp - s * kq;
                    v[k * n + q] = s * kp + c * kq;
                }
            }
        }
    }
    let mut order: Vec<usize> = (0..n).collect();
    order.sort_by(|&i, &j| a[i * n + i].total_cmp(&a[j * n + j]));
    let values = order.iter().map(|&i| a[i * n + i]).collect();
    let mut vectors = vec![0.0; n * n];
    for (to, &from) in order.iter().enumerate() {
        for k in 0..n {
            vectors[k * n + to] = v[k * n + from];
        }
    }
    (values, vectors)
}

/// How many threads a pass over `len` numbers is worth.
pub(crate) fn threads(len: usize) -> usize {
    if len < 60_000 { 1 } else { std::thread::available_parallelism().map_or(1, |n| n.get()).min(8) }
}

/// How many numbers of each vector the sums and combinations below take at a time: a stretch of
/// every vector of a block of a few dozen stays in the cache while each pair is worked over it,
/// where a whole vector at a time sent each through the memory once for every pair.
const TILE: usize = 512;

/// Σ x[t] × y[t], in four lanes.
fn dot(x: &[f64], y: &[f64]) -> f64 {
    let mut lanes = [0.0; 4];
    let (xs, ys) = (x.chunks_exact(4), y.chunks_exact(4));
    let tail: f64 = xs.remainder().iter().zip(ys.remainder()).map(|(x, y)| x * y).sum();
    for (x, y) in xs.zip(ys) {
        for l in 0..4 {
            lanes[l] += x[l] * y[l];
        }
    }
    (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]) + tail
}

/// Σ over t of a[i][t] × w[t] × b[j][t] for each i and j, a.len() × b.len() row by row; w is
/// one all along where it is not given. Where `a` and `b` are the same vectors, only the pairs
/// i ≤ j are summed and the rest mirrored.
pub(crate) fn gram<A: AsRef<[f64]> + Sync, B: AsRef<[f64]> + Sync>(a: &[A], b: &[B], w: Option<&[f64]>) -> Vec<f64> {
    let (k1, k2) = (a.len(), b.len());
    if k1 == 0 || k2 == 0 {
        return vec![0.0; k1 * k2];
    }
    let same = k1 == k2 && a.iter().zip(b).all(|(x, y)| std::ptr::eq(x.as_ref(), y.as_ref()));
    let n = a[0].as_ref().len();
    let count = threads(n * (k1 + k2));
    let per = n.div_ceil(count).max(1);
    let parts: Vec<Vec<f64>> = std::thread::scope(|scope| {
        let handles: Vec<_> = (0..count)
            .filter(|t| t * per < n)
            .map(|t| {
                crate::threads::spawn(scope, move || {
                    let (lo, hi) = (t * per, ((t + 1) * per).min(n));
                    let mut out = vec![0.0; k1 * k2];
                    let mut weighted = [0.0; TILE];
                    let mut start = lo;
                    while start < hi {
                        let end = (start + TILE).min(hi);
                        for i in 0..k1 {
                            let x = &a[i].as_ref()[start..end];
                            let x = match w {
                                Some(w) => {
                                    for ((o, x), w) in weighted.iter_mut().zip(x).zip(&w[start..end]) {
                                        *o = x * w;
                                    }
                                    &weighted[..end - start]
                                }
                                None => x,
                            };
                            for j in if same { i } else { 0 }..k2 {
                                out[i * k2 + j] += dot(x, &b[j].as_ref()[start..end]);
                            }
                        }
                        start = end;
                    }
                    out
                })
            })
            .collect();
        handles.into_iter().map(|h| h.join().expect("a thread that sums")).collect()
    });
    let mut out = vec![0.0; k1 * k2];
    for part in parts {
        for (o, p) in out.iter_mut().zip(part) {
            *o += p;
        }
    }
    if same {
        for i in 0..k1 {
            for j in 0..i {
                out[i * k2 + j] = out[j * k2 + i];
            }
        }
    }
    out
}

/// The `cols` columns Σ_i basis[i] × c[i][j], c being basis.len() × cols row by row.
pub(crate) fn mix(basis: &[&[f64]], c: &[f64], cols: usize) -> Vec<Vec<f64>> {
    let k = basis.len();
    let n = basis.first().map_or(0, |b| b.len());
    let mut out = vec![vec![0.0; n]; cols];
    if k == 0 || n == 0 || cols == 0 {
        return out;
    }
    let count = threads(n * (k + cols));
    let per = n.div_ceil(count).max(1);
    let mut chunks: Vec<Vec<&mut [f64]>> = (0..count).map(|_| Vec::with_capacity(cols)).collect();
    for column in out.iter_mut() {
        for (t, piece) in column.chunks_mut(per).enumerate() {
            chunks[t].push(piece);
        }
    }
    std::thread::scope(|scope| {
        for (t, mut mine) in chunks.into_iter().enumerate() {
            if mine.is_empty() {
                continue;
            }
            crate::threads::spawn(scope, move || {
                let lo = t * per;
                let len = mine[0].len();
                let mut start = 0;
                while start < len {
                    let end = (start + TILE).min(len);
                    for (j, piece) in mine.iter_mut().enumerate() {
                        let piece = &mut piece[start..end];
                        for i in 0..k {
                            let cij = c[i * cols + j];
                            if cij == 0.0 {
                                continue;
                            }
                            let source = &basis[i][lo + start..lo + end];
                            for (o, s) in piece.iter_mut().zip(source) {
                                *o += cij * s;
                            }
                        }
                    }
                    start = end;
                }
            });
        }
    });
    out
}

/// The columns of `v` made orthonormal under the weights `w` as combinations of themselves,
/// leaving out the directions they hardly span: what is given back may have fewer. `with`, a
/// list of the same length, is combined alike (K v, say, made with v).
pub(crate) fn orthonormal(v: Vec<Vec<f64>>, with: Option<Vec<Vec<f64>>>, w: &[f64]) -> (Vec<Vec<f64>>, Option<Vec<Vec<f64>>>) {
    let k = v.len();
    if k == 0 {
        return (v, with);
    }
    let g = gram(&v, &v, Some(w));
    let d: Vec<f64> = (0..k).map(|i| g[i * k + i].max(0.0).sqrt()).collect();
    let largest = d.iter().cloned().fold(0.0, f64::max);
    if !(largest > 0.0) {
        return (Vec::new(), with.map(|_| Vec::new()));
    }
    let mut scaled = vec![0.0; k * k];
    for i in 0..k {
        for j in 0..k {
            if d[i] > 1e-150 * largest && d[j] > 1e-150 * largest {
                scaled[i * k + j] = 0.5 * (g[i * k + j] + g[j * k + i]) / (d[i] * d[j]);
            }
        }
    }
    let (theta, z) = symmetric(&scaled, k);
    let top = theta.last().cloned().unwrap_or(0.0);
    let keep: Vec<usize> = (0..k).filter(|&i| theta[i] > 1e-10 * top).collect();
    let cols = keep.len();
    let mut t = vec![0.0; k * cols];
    for (c, &e) in keep.iter().enumerate() {
        let s = 1.0 / theta[e].sqrt();
        for i in 0..k {
            if d[i] > 1e-150 * largest {
                t[i * cols + c] = z[i * k + e] * s / d[i];
            }
        }
    }
    let refs: Vec<&[f64]> = v.iter().map(|x| x.as_slice()).collect();
    let out = mix(&refs, &t, cols);
    let with = with.map(|other| {
        let refs: Vec<&[f64]> = other.iter().map(|x| x.as_slice()).collect();
        mix(&refs, &t, cols)
    });
    (out, with)
}
