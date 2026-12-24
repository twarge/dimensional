// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! A sketch curve held to an equation the user writes, such as
//! `y = a*x^2 + c`, in the sketch's own x and y, or to two in a variable t
//! that runs along it, `x = r*cos(t), y = r*sin(t)`.
//!
//! The names in it other than x, y and t (and the constants pi and e) are
//! its parameters: unknowns the solver works out alongside the points, so
//! that the curve's ends, and any point put on it, satisfy the equation; a
//! curve in t also has an unknown t for each such point. Here the
//! equation is read (by Calcium's parser, the one the number fields use),
//! worked out at a point with its derivatives, and laid out as the curve it
//! says between two ends: the shape that is drawn and swept. Any other
//! equation in x and y, `2x^2 + y^2 = a`, is followed from one end to the
//! other in small steps, each brought back onto the curve. How it becomes
//! constraints the solver can hold is in solve.rs.

use calcium_core::ast::Expr;
use serde::Serialize;

/// A function an equation can call.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Func {
    Sin,
    Cos,
    Tan,
    Asin,
    Acos,
    Atan,
    Sinh,
    Cosh,
    Tanh,
    Exp,
    Ln,
    Log10,
    Log2,
    Sqrt,
    Cbrt,
    Abs,
}

impl Func {
    fn named(name: &str) -> Option<Func> {
        Some(match name {
            "sin" => Func::Sin,
            "cos" => Func::Cos,
            "tan" => Func::Tan,
            "asin" | "arcsin" => Func::Asin,
            "acos" | "arccos" => Func::Acos,
            "atan" | "arctan" => Func::Atan,
            "sinh" => Func::Sinh,
            "cosh" => Func::Cosh,
            "tanh" => Func::Tanh,
            "exp" => Func::Exp,
            "ln" => Func::Ln,
            "log10" => Func::Log10,
            "log2" => Func::Log2,
            "sqrt" | "√" => Func::Sqrt,
            "cbrt" => Func::Cbrt,
            "abs" => Func::Abs,
            _ => return None,
        })
    }

    /// Its value at `u` and its slope there.
    pub fn at(self, u: f64) -> (f64, f64) {
        match self {
            Func::Sin => (u.sin(), u.cos()),
            Func::Cos => (u.cos(), -u.sin()),
            Func::Tan => {
                let t = u.tan();
                (t, 1.0 + t * t)
            }
            Func::Asin => (u.asin(), 1.0 / (1.0 - u * u).sqrt()),
            Func::Acos => (u.acos(), -1.0 / (1.0 - u * u).sqrt()),
            Func::Atan => (u.atan(), 1.0 / (1.0 + u * u)),
            Func::Sinh => (u.sinh(), u.cosh()),
            Func::Cosh => (u.cosh(), u.sinh()),
            Func::Tanh => {
                let t = u.tanh();
                (t, 1.0 - t * t)
            }
            Func::Exp => {
                let e = u.exp();
                (e, e)
            }
            Func::Ln => (u.ln(), 1.0 / u),
            Func::Log10 => (u.log10(), 1.0 / (u * std::f64::consts::LN_10)),
            Func::Log2 => (u.log2(), 1.0 / (u * std::f64::consts::LN_2)),
            Func::Sqrt => {
                let s = u.sqrt();
                (s, 0.5 / s)
            }
            Func::Cbrt => {
                let c = u.cbrt();
                (c, 1.0 / (3.0 * c * c))
            }
            Func::Abs => (u.abs(), if u < 0.0 { -1.0 } else { 1.0 }),
        }
    }
}

/// An equation's side, read.
#[derive(Clone, Debug, PartialEq)]
pub enum Node {
    Num(f64),
    X,
    Y,
    /// A parameter, by its place in `Equation::params`.
    Param(usize),
    Add(Vec<Node>),
    Mul(Vec<Node>),
    Pow(Box<Node>, Box<Node>),
    Call(Func, Box<Node>),
}

/// How an equation holds a curve.
#[derive(Clone, Debug, PartialEq)]
pub enum Form {
    /// `y = f(x)`: the curve runs over x between its ends.
    Graph(Node),
    /// `x = f(y)`: the curve runs over y.
    Sideways(Node),
    /// `f(x, y) = 0`, anything else: the curve is where it holds.
    Implicit(Node),
    /// `x = f(t), y = g(t)`: the curve runs over t, and these say where it
    /// is at each t. Each is read with t in x's place, `f.eval(t, 0, p)`,
    /// as neither can mention x or y.
    Parametric(Node, Node),
}

#[derive(Clone, Debug, PartialEq)]
pub struct Equation {
    pub form: Form,
    /// The names of its parameters, in the order they are first written.
    pub params: Vec<String>,
}

/// What `check` tells the app of an equation it has been given.
#[derive(Serialize, Debug, PartialEq)]
pub struct Checked {
    /// "graph", "sideways", "implicit" or "parametric".
    pub form: &'static str,
    pub params: Vec<String>,
}

impl Node {
    /// Whether it mentions `what`, X or Y.
    fn mentions(&self, what: &Node) -> bool {
        if self == what {
            return true;
        }
        match self {
            Node::Add(items) | Node::Mul(items) => items.iter().any(|n| n.mentions(what)),
            Node::Pow(a, b) => a.mentions(what) || b.mentions(what),
            Node::Call(_, a) => a.mentions(what),
            _ => false,
        }
    }

    /// Its value at `(x, y)` with the parameters at `p`, and its slopes
    /// along x and along y.
    pub fn eval(&self, x: f64, y: f64, p: &[f64]) -> (f64, f64, f64) {
        match self {
            Node::Num(v) => (*v, 0.0, 0.0),
            Node::X => (x, 1.0, 0.0),
            Node::Y => (y, 0.0, 1.0),
            Node::Param(i) => (p.get(*i).copied().unwrap_or(f64::NAN), 0.0, 0.0),
            Node::Add(items) => items.iter().fold((0.0, 0.0, 0.0), |(v, dx, dy), n| {
                let (a, ax, ay) = n.eval(x, y, p);
                (v + a, dx + ax, dy + ay)
            }),
            Node::Mul(items) => items.iter().fold((1.0, 0.0, 0.0), |(v, dx, dy), n| {
                let (a, ax, ay) = n.eval(x, y, p);
                (v * a, dx * a + v * ax, dy * a + v * ay)
            }),
            Node::Pow(base, exp) => {
                let (b, bx, by) = base.eval(x, y, p);
                let (e, ex, ey) = exp.eval(x, y, p);
                let v = b.powf(e);
                // d(b^e) = e b^(e-1) db + b^e ln b de; the second only where
                // the exponent changes, so a negative base to a constant
                // power has a slope.
                let along = |db: f64, de: f64| {
                    let mut d = if db != 0.0 { e * b.powf(e - 1.0) * db } else { 0.0 };
                    if de != 0.0 {
                        d += v * b.ln() * de;
                    }
                    d
                };
                (v, along(bx, ex), along(by, ey))
            }
            Node::Call(f, arg) => {
                let (u, ux, uy) = arg.eval(x, y, p);
                let (v, slope) = f.at(u);
                (v, slope * ux, slope * uy)
            }
        }
    }

    /// The node with every part that mentions neither x, y nor a
    /// parameter worked out.
    fn folded(self) -> Node {
        match self {
            Node::Add(items) => {
                let items: Vec<Node> = items.into_iter().map(Node::folded).collect();
                let constant: f64 = items.iter().filter_map(Node::number).sum();
                let mut rest: Vec<Node> = items.into_iter().filter(|n| n.number().is_none()).collect();
                if rest.is_empty() {
                    return Node::Num(constant);
                }
                if constant != 0.0 {
                    rest.push(Node::Num(constant));
                }
                if rest.len() == 1 { rest.pop().unwrap() } else { Node::Add(rest) }
            }
            Node::Mul(items) => {
                let items: Vec<Node> = items.into_iter().map(Node::folded).collect();
                let constant: f64 = items.iter().filter_map(Node::number).product();
                let mut rest: Vec<Node> = items.into_iter().filter(|n| n.number().is_none()).collect();
                if rest.is_empty() || constant == 0.0 {
                    return Node::Num(constant);
                }
                if constant != 1.0 {
                    rest.insert(0, Node::Num(constant));
                }
                if rest.len() == 1 { rest.pop().unwrap() } else { Node::Mul(rest) }
            }
            Node::Pow(a, b) => match (a.folded(), b.folded()) {
                (Node::Num(a), Node::Num(b)) => Node::Num(a.powf(b)),
                (_, Node::Num(b)) if b == 0.0 => Node::Num(1.0),
                (a, Node::Num(b)) if b == 1.0 => a,
                (a, b) => Node::Pow(Box::new(a), Box::new(b)),
            },
            Node::Call(f, a) => match a.folded() {
                Node::Num(u) => Node::Num(f.at(u).0),
                a => Node::Call(f, Box::new(a)),
            },
            other => other,
        }
    }

    pub fn number(&self) -> Option<f64> {
        if let Node::Num(v) = self { Some(*v) } else { None }
    }
}

/// The names in `text` in the order they are written: what decides the
/// order the parameters are listed in.
fn names_in_order(text: &str) -> Vec<String> {
    let mut names = Vec::new();
    let mut word = String::new();
    let mut after_digit = false;
    for c in text.chars().chain(std::iter::once(' ')) {
        if c.is_alphabetic() || c == '_' || (!word.is_empty() && c.is_ascii_digit()) {
            if word.is_empty() && after_digit && c == 'e' {
                // An exponent, as in 1e3.
                continue;
            }
            word.push(c);
        } else {
            if !word.is_empty() && !names.contains(&word) {
                names.push(std::mem::take(&mut word));
            }
            word.clear();
            after_digit = c.is_ascii_digit() || (after_digit && c == '.');
        }
    }
    names
}

struct Reader {
    /// The parameters met so far.
    params: Vec<String>,
    /// Reading a side of a curve in t: t is read as `Node::X`, and x and y
    /// may not be said.
    along: bool,
}

/// What a curve in t is written as.
const ALONG: &str = "x = r*cos(t), y = r*sin(t)";
/// Where along t a point is looked for when nothing says where its curve's
/// ends are.
pub const WIDE: (f64, f64) = (-10.0, 10.0);

impl Reader {
    fn node(&mut self, expr: &Expr) -> Result<Node, String> {
        Ok(match expr {
            Expr::Num(n, _) => Node::Num(n.to_f64()),
            Expr::Var(name) => match name.as_str() {
                "t" if self.along => Node::X,
                "x" | "y" if self.along => {
                    return Err(format!("A curve in t says x and y in t alone: {name} cannot be on the right, {ALONG}."));
                }
                "x" => Node::X,
                "y" => Node::Y,
                "pi" | "π" => Node::Num(std::f64::consts::PI),
                "e" => Node::Num(std::f64::consts::E),
                "deg" | "°" => Node::Num(std::f64::consts::PI / 180.0),
                _ if name.contains(char::is_whitespace) => {
                    let joined = name.split_whitespace().collect::<Vec<_>>().join("*");
                    return Err(format!("Write {joined} with a * between: \"{name}\" reads as one name."));
                }
                _ if name.chars().next().is_some_and(|c| !(c.is_alphabetic() || c == '_')) => {
                    return Err(format!("\"{name}\" cannot be a parameter's name."));
                }
                _ => {
                    let at = match self.params.iter().position(|p| p == name) {
                        Some(at) => at,
                        None => {
                            self.params.push(name.clone());
                            self.params.len() - 1
                        }
                    };
                    Node::Param(at)
                }
            },
            Expr::Add(items) => Node::Add(items.iter().map(|e| self.node(e)).collect::<Result<_, _>>()?),
            Expr::Mul(items) => Node::Mul(items.iter().map(|e| self.node(e)).collect::<Result<_, _>>()?),
            Expr::Pow(a, b) => Node::Pow(Box::new(self.node(a)?), Box::new(self.node(b)?)),
            Expr::Abs(a) => Node::Call(Func::Abs, Box::new(self.node(a)?)),
            Expr::Call(name, args) => {
                let func = match Func::named(name) {
                    Some(func) => func,
                    None if name == "log" => {
                        return Err("Write ln(…) for the natural logarithm, or log10(…).".into());
                    }
                    None => return Err(format!("There is no function called {name} an equation can use.")),
                };
                match args.as_slice() {
                    [arg] if arg.name.is_none() => Node::Call(func, Box::new(self.node(&arg.value)?)),
                    _ => return Err(format!("{name} takes one thing: {name}(x).")),
                }
            }
            Expr::Error(message) => return Err(Self::said(message)),
            Expr::Relation(..) | Expr::Cmp(..) => {
                return Err("An equation says one thing equals another, once: y = a*x^2 + c.".into());
            }
            _ => return Err("That is not something a curve's equation can say.".into()),
        })
    }

    /// Calcium's message, as the app says such things.
    fn said(message: &str) -> String {
        let message = message.trim();
        let mut chars = message.chars();
        match chars.next() {
            Some(first) => format!("{}{}.", first.to_uppercase(), chars.as_str().trim_end_matches('.')),
            None => "That is not an equation.".into(),
        }
    }
}

/// Reads an equation in the sketch's x and y, `y = a*x^2 + c`, or two in
/// t, `x = r*cos(t), y = r*sin(t)`.
pub fn parse(text: &str) -> Result<Equation, String> {
    let text = text.trim();
    if text.is_empty() {
        return Err("Write the equation the curve follows, in the sketch's x and y: y = a*x^2 + c.".into());
    }
    // Two, apart by a comma or a semicolon outside any brackets, are a
    // curve in t.
    let mut depth = 0i32;
    let mut parts = vec![0];
    for (at, c) in text.char_indices() {
        match c {
            '(' | '[' | '{' => depth += 1,
            ')' | ']' | '}' => depth -= 1,
            ',' | ';' if depth == 0 => parts.push(at + 1),
            _ => {}
        }
    }
    parts.push(text.len() + 1);
    let parts: Vec<&str> = parts.windows(2).map(|w| text[w[0]..w[1] - 1].trim()).collect();
    match parts.as_slice() {
        [_] => relation(text),
        [x, y] => parametric(text, [x, y]),
        _ => Err(format!("A curve follows one equation, y = a*x^2 + c, or two in t, {ALONG}.")),
    }
}

/// The two sides of the one `=` in `text`, outside any brackets.
fn sides<'a>(text: &'a str, example: &str) -> Result<(&'a str, &'a str), String> {
    let mut depth = 0i32;
    let mut equals = Vec::new();
    let chars: Vec<(usize, char)> = text.char_indices().collect();
    for (i, &(at, c)) in chars.iter().enumerate() {
        match c {
            '(' | '[' | '{' => depth += 1,
            ')' | ']' | '}' => depth -= 1,
            '=' if depth == 0 => {
                let before = i.checked_sub(1).map(|j| chars[j].1);
                let after = chars.get(i + 1).map(|&(_, c)| c);
                if matches!(before, Some('<' | '>' | '!' | '=')) || after == Some('>') {
                    continue;
                }
                equals.push((at, if after == Some('=') { 2 } else { 1 }));
            }
            _ => {}
        }
    }
    // `==` is one sign, seen once at its first character.
    let signs: Vec<(usize, usize)> = equals.iter().copied().filter(|&(at, _)| at == 0 || !text[..at].ends_with('=')).collect();
    let (at, width) = match signs.as_slice() {
        [one] => *one,
        [] => return Err(format!("An equation has an = between its two sides: {example}.")),
        _ => return Err(format!("An equation has one = in it: {example}.")),
    };
    let (left, right) = (text[..at].trim(), text[at + width..].trim());
    if left.is_empty() || right.is_empty() {
        return Err(format!("Something goes on each side of the =: {example}."));
    }
    Ok((left, right))
}

/// The parameters `reader` met, listed as `text` writes them, which a sum
/// or a product read may not keep; and how to renumber what was read by
/// the order met to that.
fn listed(text: &str, reader: &Reader) -> (Vec<String>, Vec<usize>) {
    let order = names_in_order(text);
    let mut params = reader.params.clone();
    params.sort_by_key(|name| order.iter().position(|n| n == name).unwrap_or(usize::MAX));
    let renumber: Vec<usize> = reader.params.iter().map(|name| params.iter().position(|n| n == name).unwrap()).collect();
    (params, renumber)
}

/// One equation in x and y.
fn relation(text: &str) -> Result<Equation, String> {
    let (left, right) = sides(text, "y = a*x^2 + c")?;
    let mut reader = Reader { params: Vec::new(), along: false };
    let lhs = reader.node(&calcium_core::parser::parse_expr(left))?.folded();
    let rhs = reader.node(&calcium_core::parser::parse_expr(right))?.folded();
    let (params, renumber) = listed(text, &reader);
    let (lhs, rhs) = (renumbered(lhs, &renumber), renumbered(rhs, &renumber));
    let form = match (&lhs, &rhs) {
        (Node::Y, f) | (f, Node::Y) if !f.mentions(&Node::Y) => Form::Graph(f.clone()),
        (Node::X, f) | (f, Node::X) if !f.mentions(&Node::X) => Form::Sideways(f.clone()),
        _ => Form::Implicit(Node::Add(vec![lhs, Node::Mul(vec![Node::Num(-1.0), rhs])]).folded()),
    };
    if let Form::Implicit(f) = &form {
        if !f.mentions(&Node::X) && !f.mentions(&Node::Y) {
            return Err("The equation says nothing of x or y.".into());
        }
    }
    Ok(Equation { form, params })
}

/// Two equations in t, one saying what x is and the other what y is.
fn parametric(text: &str, parts: [&str; 2]) -> Result<Equation, String> {
    let mut reader = Reader { params: Vec::new(), along: true };
    let mut said: [Option<Node>; 2] = [None, None];
    for part in parts {
        let (left, right) = sides(part, ALONG)?;
        let (which, side) = match (left, right) {
            ("x", side) | (side, "x") => (0, side),
            ("y", side) | (side, "y") => (1, side),
            _ => return Err(format!("Each of the two says what x or what y is, in t: {ALONG}.")),
        };
        if said[which].is_some() {
            return Err(format!("Say what x is once and what y is once: {ALONG}."));
        }
        said[which] = Some(reader.node(&calcium_core::parser::parse_expr(side))?.folded());
    }
    let [Some(x), Some(y)] = said else {
        return Err(format!("Say what x is once and what y is once: {ALONG}."));
    };
    if !x.mentions(&Node::X) && !y.mentions(&Node::X) {
        return Err("Neither says anything of t: that is a point, not a curve.".into());
    }
    let (params, renumber) = listed(text, &reader);
    Ok(Equation { form: Form::Parametric(renumbered(x, &renumber), renumbered(y, &renumber)), params })
}

fn renumbered(node: Node, to: &[usize]) -> Node {
    match node {
        Node::Param(i) => Node::Param(to[i]),
        Node::Add(items) => Node::Add(items.into_iter().map(|n| renumbered(n, to)).collect()),
        Node::Mul(items) => Node::Mul(items.into_iter().map(|n| renumbered(n, to)).collect()),
        Node::Pow(a, b) => Node::Pow(Box::new(renumbered(*a, to)), Box::new(renumbered(*b, to))),
        Node::Call(f, a) => Node::Call(f, Box::new(renumbered(*a, to))),
        other => other,
    }
}

/// What the app is told of an equation as it is typed.
pub fn check(text: &str) -> Result<Checked, String> {
    let equation = parse(text)?;
    let form = match equation.form {
        Form::Graph(_) => "graph",
        Form::Sideways(_) => "sideways",
        Form::Implicit(_) => "implicit",
        Form::Parametric(..) => "parametric",
    };
    Ok(Checked { form, params: equation.params })
}

/// A curve as a B-spline by its poles, as `sketch::Poles` reads one.
#[derive(Serialize, Clone, Debug, PartialEq)]
pub struct Shape {
    pub degree: usize,
    pub poles: Vec<[f64; 2]>,
    pub knots: Vec<f64>,
    pub mults: Vec<usize>,
}

/// The most pieces a curve is laid out in.
const MOST_PIECES: usize = 512;
/// The fewest, so that it draws smoothly and its nearest point is near.
const FEWEST_PIECES: usize = 8;

impl Equation {
    /// How far `(x, y)` is from satisfying it, in the sense its form has:
    /// the gap in y for a graph, in x for one on its side, and the value of
    /// the one side less the other for any other. A curve in t has none
    /// without a t (see `fit_along`).
    pub fn residual(&self, x: f64, y: f64, p: &[f64]) -> f64 {
        match &self.form {
            Form::Graph(f) => y - f.eval(x, y, p).0,
            Form::Sideways(f) => x - f.eval(x, y, p).0,
            Form::Implicit(f) => f.eval(x, y, p).0,
            Form::Parametric(..) => f64::NAN,
        }
    }

    /// A curve in t's point at `t`, and its slope along t there.
    pub fn at(&self, t: f64, p: &[f64]) -> Option<([f64; 2], [f64; 2])> {
        let Form::Parametric(f, g) = &self.form else { return None };
        let ((x, dx, _), (y, dy, _)) = (f.eval(t, 0.0, p), g.eval(t, 0.0, p));
        Some(([x, y], [dx, dy]))
    }

    /// The t between `lo` and `hi` at which a curve in t comes nearest
    /// `to`: each nearest of many tried taken closer by Gauss-Newton steps
    /// on the distance, and of those as near as the nearest, the one
    /// nearest t = 0, so that a curve that comes round again is met on its
    /// first time round.
    pub fn nearest_t(&self, to: [f64; 2], p: &[f64], lo: f64, hi: f64) -> Option<f64> {
        let (lo, hi) = if lo <= hi { (lo, hi) } else { (hi, lo) };
        const TRIED: usize = 512;
        let tried: Vec<(f64, Option<f64>)> = (0..=TRIED)
            .map(|i| {
                let t = lo + (hi - lo) * i as f64 / TRIED as f64;
                (t, self.gap(t, to, p))
            })
            .collect();
        let mut found: Vec<(f64, f64)> = Vec::new();
        for (i, &(t, d)) in tried.iter().enumerate() {
            let Some(d) = d else { continue };
            let not_nearer = |j: Option<usize>| j.and_then(|j| tried.get(j)).and_then(|&(_, e)| e).is_none_or(|e| e >= d);
            if not_nearer(i.checked_sub(1)) && not_nearer(Some(i + 1)) {
                found.push(self.closer(to, p, t, d, lo, hi));
            }
        }
        let nearest = found.iter().map(|&(_, d)| d).fold(f64::INFINITY, f64::min);
        found
            .into_iter()
            .filter(|&(_, d)| d <= nearest * (1.0 + 1e-9) + 1e-9)
            .min_by(|a, b| a.0.abs().total_cmp(&b.0.abs()))
            .map(|(t, _)| t)
    }

    /// How far a curve in t is from `to` at `t`.
    fn gap(&self, t: f64, to: [f64; 2], p: &[f64]) -> Option<f64> {
        let (at, _) = self.at(t, p)?;
        let d = (at[0] - to[0]).hypot(at[1] - to[1]);
        d.is_finite().then_some(d)
    }

    /// From `t`, `now` away from `to`, Gauss-Newton steps nearer it, within
    /// `lo..=hi`: the t reached and how far it is.
    fn closer(&self, to: [f64; 2], p: &[f64], mut t: f64, mut now: f64, lo: f64, hi: f64) -> (f64, f64) {
        for _ in 0..40 {
            let Some((at, slope)) = self.at(t, p) else { break };
            let along = (at[0] - to[0]) * slope[0] + (at[1] - to[1]) * slope[1];
            let bend = slope[0] * slope[0] + slope[1] * slope[1];
            if !(bend > 1e-300) || !along.is_finite() {
                break;
            }
            let mut step = -along / bend;
            let mut moved = false;
            for _ in 0..30 {
                let next = (t + step).clamp(lo, hi);
                if let Some(d) = self.gap(next, to, p) && d <= now {
                    moved = (next - t).abs() > 1e-15 * (1.0 + t.abs());
                    (t, now) = (next, d);
                    break;
                }
                step /= 2.0;
            }
            if !moved {
                break;
            }
        }
        (t, now)
    }

    /// The parameters that bring it nearest to passing through `points`,
    /// in the least-squares sense of `residual`, starting from `start`;
    /// those `held` stay as they are.
    pub fn fit(&self, points: &[[f64; 2]], start: &[f64], held: &[bool]) -> Vec<f64> {
        if points.is_empty() {
            return start.to_vec();
        }
        least_squares(start, held, |p| points.iter().map(|q| self.residual(q[0], q[1], p)).collect())
    }

    /// The parameters, and a t for each of `points`, that bring a curve in
    /// t nearest to passing through them, in the least-squares sense of
    /// the gaps in x and y, starting from `start` and, where they are
    /// given, from the first and last point's t, `ends`: each the t and
    /// whether it is held. The rest of the points start where the curve
    /// with `start` comes nearest them. Those held stay as they are.
    pub fn fit_along(
        &self,
        points: &[[f64; 2]],
        start: &[f64],
        held: &[bool],
        ends: [Option<(f64, bool)>; 2],
    ) -> (Vec<f64>, Vec<f64>) {
        let (n, m) = (points.len(), start.len());
        let (lo, hi) = match ends {
            [Some((a, _)), Some((b, _))] if (b - a).abs() > 1e-9 => (a.min(b), a.max(b)),
            _ => WIDE,
        };
        let mut ts: Vec<f64> = points.iter().map(|&q| self.nearest_t(q, start, lo, hi).unwrap_or(0.0)).collect();
        let mut fixed: Vec<bool> = (0..m).map(|i| held.get(i).copied().unwrap_or(false)).collect();
        fixed.extend(std::iter::repeat_n(false, n));
        for (k, end) in ends.iter().enumerate() {
            let i = if k == 0 { 0 } else { n.saturating_sub(1) };
            if let Some((t, held)) = *end && i < n {
                ts[i] = t;
                fixed[m + i] = held;
            }
        }
        let gaps = |v: &[f64]| -> Vec<f64> {
            let (p, ts) = v.split_at(m);
            points
                .iter()
                .zip(ts)
                .flat_map(|(q, &t)| match self.at(t, p) {
                    Some((at, _)) => [at[0] - q[0], at[1] - q[1]],
                    None => [f64::NAN; 2],
                })
                .collect()
        };
        // The parameters first, each point staying where along t it was
        // found, so that the points do not wander round a curve far from
        // them; then both.
        let mut first = start.to_vec();
        first.extend(&ts);
        let only_parameters: Vec<bool> = fixed.iter().enumerate().map(|(i, &f)| f || i >= m).collect();
        let first = least_squares(&first, &only_parameters, gaps);
        let solved = least_squares(&first, &fixed, gaps);
        let (p, ts) = solved.split_at(m);
        (p.to_vec(), ts.to_vec())
    }

    /// Where a point near `at` that satisfies it is: on a graph, the point
    /// above or below; on its side, beside; otherwise found down the slope.
    pub fn onto(&self, at: [f64; 2], p: &[f64]) -> [f64; 2] {
        match &self.form {
            Form::Graph(f) => [at[0], f.eval(at[0], at[1], p).0],
            Form::Sideways(f) => [f.eval(at[0], at[1], p).0, at[1]],
            Form::Parametric(..) => {
                let t = self.nearest_t(at, p, WIDE.0, WIDE.1);
                t.and_then(|t| self.at(t, p)).map_or(at, |(q, _)| q)
            }
            Form::Implicit(f) => {
                let mut q = at;
                for _ in 0..50 {
                    let (v, gx, gy) = f.eval(q[0], q[1], p);
                    let g2 = gx * gx + gy * gy;
                    if !v.is_finite() || g2 < 1e-300 {
                        return at;
                    }
                    q = [q[0] - v * gx / g2, q[1] - v * gy / g2];
                    if v.abs() < 1e-12 * (1.0 + q[0].abs() + q[1].abs()) {
                        break;
                    }
                }
                q
            }
        }
    }

    /// The curve between `from` and `to`, both of which satisfy it, with
    /// its parameters at `p`, as a cubic B-spline whose pieces each match
    /// the equation and its slope at their ends: exact where the equation
    /// is a polynomial of degree three or less, and elsewhere within
    /// `tolerance` of it, checked at each piece's quarter points. A curve
    /// in t runs between its ends' t, `ends`; any other curve goes the way
    /// `way` finds, nearer the points `via` (see there).
    pub fn shape(
        &self,
        from: [f64; 2],
        to: [f64; 2],
        p: &[f64],
        tolerance: f64,
        ends: Option<[f64; 2]>,
        via: &[[f64; 2]],
    ) -> Result<Shape, String> {
        let mut shape = match &self.form {
            Form::Graph(f) => over(from[0], to[0], "x", tolerance, |s| {
                let (v, dx, _) = f.eval(s, 0.0, p);
                ([s, v], [1.0, dx])
            })?,
            Form::Sideways(f) => over(from[1], to[1], "y", tolerance, |s| {
                let (v, _, dy) = f.eval(0.0, s, p);
                ([v, s], [dy, 1.0])
            })?,
            Form::Parametric(f, g) => {
                let Some([t0, t1]) = ends else {
                    return Err("Where along t the curve's ends are is not known.".into());
                };
                over(t0, t1, "t", tolerance, |s| {
                    let ((x, dx, _), (y, dy, _)) = (f.eval(s, 0.0, p), g.eval(s, 0.0, p));
                    ([x, y], [dx, dy])
                })?
            }
            Form::Implicit(f) => {
                let way = self.way(from, to, p, via)?;
                laid_along(f, p, way, tolerance, closeness(from, to))?
            }
        };
        // Its ends exactly where the curve's are, not a rounding away, so
        // that what meets them still does.
        shape.poles[0] = from;
        let last = shape.poles.len() - 1;
        shape.poles[last] = to;
        Ok(shape)
    }
}

/// A curve over `s` (which the sketch calls `name`) from `s0` to `s1`, its
/// point and its slope along `s` at `s` given by `at`, laid out in cubic
/// pieces each matching both at its ends. Its knots are how far along `s`
/// each piece starts.
/// A point on an implicit curve and the way the curve goes there, a unit
/// vector.
pub type Along = ([f64; 2], [f64; 2]);

/// The most a step along an implicit curve may turn, in radians.
const TURN: f64 = 0.2;
/// The most steps taken one way along an implicit curve.
const MOST_STEPS: usize = 4096;

/// Why a curve followed one way from an end did not come to the other.
#[derive(PartialEq, Debug)]
enum Stop {
    /// It came back round to where it began.
    Round,
    /// It went off, further than the curve could go between the ends.
    Away,
    /// It could not go on: the curve comes to a point there, or ends.
    Stuck,
}

impl Equation {
    /// The way along an implicit curve from `from` to `to`, both on it, as
    /// points on it, several to the distance between them, each with the
    /// way the curve goes there. The curve is followed both ways from
    /// `from`: of two ways that come to `to`, as round a closed curve, the
    /// one that passes nearer the points `via`, and with none, the shorter.
    /// Through a point where the curve crosses itself it goes straight on.
    pub fn way(&self, from: [f64; 2], to: [f64; 2], p: &[f64], via: &[[f64; 2]]) -> Result<Vec<Along>, String> {
        let Form::Implicit(f) = &self.form else {
            return Err("Only a curve on an equation in x and y alike is followed from end to end.".into());
        };
        let chord = distance(from, to);
        if !(chord > 1e-9) {
            return Err(
                "The curve's ends are at the same place, so the equation says nothing of what is between them.".into(),
            );
        }
        let (v, g) = slope(f, from, p);
        let norm = g[0].hypot(g[1]);
        if !v.is_finite() || !(norm > 0.0) || !norm.is_finite() {
            return Err("The curve goes no one way at its start, so it cannot be followed from there.".into());
        }
        // How far from the start a way may wander before it is given up.
        let reach = 16.0 * via.iter().fold(chord, |r, &q| r.max(distance(from, q)));
        let mut ways = Vec::new();
        let mut stops = Vec::new();
        for sign in [1.0, -1.0] {
            let ahead = [-g[1] / norm * sign, g[0] / norm * sign];
            match follow(f, p, from, to, ahead, reach) {
                Ok(way) => ways.push(way),
                Err(stop) => stops.push(stop),
            }
        }
        let missed = |way: &[Along]| via.iter().map(|&q| apart(way, q).powi(2)).sum::<f64>();
        let length = |way: &[Along]| way.windows(2).map(|w| distance(w[0].0, w[1].0)).sum::<f64>();
        ways.sort_by(|a, b| {
            let (ma, mb) = (missed(a), missed(b));
            if (ma - mb).abs() > 1e-9 * chord * chord { ma.total_cmp(&mb) } else { length(a).total_cmp(&length(b)) }
        });
        match ways.into_iter().next() {
            Some(way) => Ok(way),
            None if stops.contains(&Stop::Stuck) && !stops.contains(&Stop::Round) => Err(
                "The curve comes to a point or ends between the curve's ends, so it cannot be followed from one to the other."
                    .into(),
            ),
            None => Err(
                "The curve's ends are on different pieces of it: followed either way from one, it never comes to the other."
                    .into(),
            ),
        }
    }
}

/// How far along `way` the point `q` is, as a share of its length: where
/// on the lines between the way's points `q` is nearest. A point put
/// there by `Equation::on_way_at` is found where it was put.
pub fn share_of(way: &[Along], q: [f64; 2]) -> Option<f64> {
    let (mut best, mut at, mut gone) = (f64::INFINITY, 0.0, 0.0);
    for w in way.windows(2) {
        let (a, b) = (w[0].0, w[1].0);
        let d = [b[0] - a[0], b[1] - a[1]];
        let length = d[0].hypot(d[1]);
        if length > 0.0 {
            let u = (((q[0] - a[0]) * d[0] + (q[1] - a[1]) * d[1]) / (length * length)).clamp(0.0, 1.0);
            let off = distance(q, [a[0] + d[0] * u, a[1] + d[1] * u]);
            if off < best {
                (best, at) = (off, gone + u * length);
            }
        }
        gone += length;
    }
    (best.is_finite() && gone > 0.0).then(|| at / gone)
}

impl Equation {
    /// The point on an implicit curve `share` of the way along `way`: the
    /// point on the lines between the way's points that far along, carried
    /// square off its line onto the curve.
    pub fn on_way_at(&self, way: &[Along], share: f64, p: &[f64]) -> Option<[f64; 2]> {
        let Form::Implicit(f) = &self.form else { return None };
        let total: f64 = way.windows(2).map(|w| distance(w[0].0, w[1].0)).sum();
        let mut left = total * share.clamp(0.0, 1.0);
        let close = closeness(way.first()?.0, way.last()?.0);
        for (i, w) in way.windows(2).enumerate() {
            let (a, b) = (w[0].0, w[1].0);
            let length = distance(a, b);
            if !(left <= length && length > 0.0) && i + 2 < way.len() {
                left -= length;
                continue;
            }
            let u = if length > 0.0 { (left / length).min(1.0) } else { 0.0 };
            let m = [a[0] + (b[0] - a[0]) * u, a[1] + (b[1] - a[1]) * u];
            let n = [-(b[1] - a[1]) / length, (b[0] - a[0]) / length];
            // Along n until f is nothing there.
            let mut along = 0.0;
            for _ in 0..20 {
                let q = [m[0] + along * n[0], m[1] + along * n[1]];
                let (v, g) = slope(f, q, p);
                let across = g[0] * n[0] + g[1] * n[1];
                if !v.is_finite() || !(across.abs() > 1e-300) {
                    break;
                }
                if v.abs() <= close * g[0].hypot(g[1]) {
                    return Some(q);
                }
                along -= v / across;
            }
            return Some(self.onto(m, p)).filter(|q| q.iter().all(|v| v.is_finite()));
        }
        None
    }
}

fn distance(a: [f64; 2], b: [f64; 2]) -> f64 {
    (b[0] - a[0]).hypot(b[1] - a[1])
}

/// How near a point on the curve between `from` and `to` is brought to it.
fn closeness(from: [f64; 2], to: [f64; 2]) -> f64 {
    1e-12 * (distance(from, to) + from[0].abs().max(from[1].abs()) + to[0].abs().max(to[1].abs()))
}

/// How far `q` is from the nearest of the lines between `way`'s points.
fn apart(way: &[Along], q: [f64; 2]) -> f64 {
    way.windows(2)
        .map(|w| {
            let (a, b) = (w[0].0, w[1].0);
            let d = [b[0] - a[0], b[1] - a[1]];
            let dd = d[0] * d[0] + d[1] * d[1];
            let u = if dd > 0.0 { (((q[0] - a[0]) * d[0] + (q[1] - a[1]) * d[1]) / dd).clamp(0.0, 1.0) } else { 0.0 };
            distance(q, [a[0] + d[0] * u, a[1] + d[1] * u])
        })
        .fold(f64::INFINITY, f64::min)
}

/// `f` at `q`, and its slope there.
fn slope(f: &Node, q: [f64; 2], p: &[f64]) -> (f64, [f64; 2]) {
    let (v, gx, gy) = f.eval(q[0], q[1], p);
    (v, [gx, gy])
}

/// The way the curve goes where its slope is `g`, the one nearer `like`.
fn going(g: [f64; 2], like: [f64; 2]) -> Option<[f64; 2]> {
    let norm = g[0].hypot(g[1]);
    if !(norm > 0.0) || !norm.is_finite() {
        return None;
    }
    let on = [-g[1] / norm, g[0] / norm];
    Some(if on[0] * like[0] + on[1] * like[1] < 0.0 { [-on[0], -on[1]] } else { on })
}

/// The point on `f = 0` that steps down its slope from `q` come to, within
/// `close`, and the slope there.
fn onto_curve(f: &Node, p: &[f64], mut q: [f64; 2], close: f64) -> Option<([f64; 2], [f64; 2])> {
    for _ in 0..16 {
        let (v, g) = slope(f, q, p);
        let g2 = g[0] * g[0] + g[1] * g[1];
        if !v.is_finite() || !(g2 > 1e-300) || !g2.is_finite() {
            return None;
        }
        if v.abs() <= close * g2.sqrt() {
            return Some((q, g));
        }
        q = [q[0] - v * g[0] / g2, q[1] - v * g[1] / g2];
    }
    None
}

/// The way the curve goes at `end`, when `end` is within a step of `h`
/// from `q` going `t`: ahead, near the way the curve goes, and the curve
/// going on there much as it goes at `q`.
fn arrives(f: &Node, p: &[f64], q: [f64; 2], t: [f64; 2], end: [f64; 2], h: f64) -> Option<[f64; 2]> {
    let d = [end[0] - q[0], end[1] - q[1]];
    let length = d[0].hypot(d[1]);
    if length > 1.05 * h || (length > 0.0 && (d[0] * t[0] + d[1] * t[1]) < length * TURN.cos()) {
        return None;
    }
    let on = going(slope(f, end, p).1, t)?;
    (on[0] * t[0] + on[1] * t[1] >= (2.0 * TURN).cos()).then_some(on)
}

/// Whether `end` is on the curve between `a` and `b`, a step apart: beside
/// the line between them, within what a turn of `TURN` bows it.
fn passes(a: [f64; 2], b: [f64; 2], end: [f64; 2]) -> bool {
    let d = [b[0] - a[0], b[1] - a[1]];
    let dd = d[0] * d[0] + d[1] * d[1];
    if !(dd > 0.0) {
        return false;
    }
    let u = ((end[0] - a[0]) * d[0] + (end[1] - a[1]) * d[1]) / dd;
    let off = ((end[0] - a[0]) * d[1] - (end[1] - a[1]) * d[0]).abs() / dd.sqrt();
    (0.0..=1.0).contains(&u) && off <= 0.04 * dd.sqrt()
}

/// Follows `f = 0` from `from` going `ahead` until it comes to `to`: in
/// steps of at most an eighth of the distance between them, and short
/// enough that the curve turns at most `TURN` in one, each taken along
/// the curve's way and brought back onto it.
fn follow(f: &Node, p: &[f64], from: [f64; 2], to: [f64; 2], ahead: [f64; 2], reach: f64) -> Result<Vec<Along>, Stop> {
    let chord = distance(from, to);
    let (longest, shortest, close) = (chord / 8.0, chord * 1e-9, closeness(from, to));
    let mut h = longest / 2.0;
    let mut way = vec![(from, ahead)];
    let (mut q, mut t) = (from, ahead);
    for _ in 0..MOST_STEPS {
        if let Some(on) = arrives(f, p, q, t, to, h) {
            way.push((to, on));
            return Ok(way);
        }
        if way.len() > 2 && arrives(f, p, q, t, from, h).is_some() {
            return Err(Stop::Round);
        }
        let guess = [q[0] + h * t[0], q[1] + h * t[1]];
        let step = onto_curve(f, p, guess, close).and_then(|(next, g)| {
            let on = going(g, t)?;
            let turned = (on[0] * t[0] + on[1] * t[1]).clamp(-1.0, 1.0).acos();
            let forward = (next[0] - q[0]) * t[0] + (next[1] - q[1]) * t[1];
            (turned <= TURN && forward > 0.0 && distance(next, guess) <= 0.25 * h).then_some((next, on, turned))
        });
        let Some((next, on, turned)) = step else {
            h /= 2.0;
            if h < shortest {
                return Err(Stop::Stuck);
            }
            continue;
        };
        // A step that went past the other end stops there.
        if passes(q, next, to)
            && let Some(at) = going(slope(f, to, p).1, on)
        {
            way.push((to, at));
            return Ok(way);
        }
        if way.len() > 2 && passes(q, next, from) {
            return Err(Stop::Round);
        }
        way.push((next, on));
        (q, t) = (next, on);
        if distance(q, from) > reach {
            return Err(Stop::Away);
        }
        if turned < TURN / 4.0 {
            h = (h * 1.5).min(longest);
        }
    }
    Err(Stop::Away)
}

/// The curve along `way` as a cubic B-spline: a piece between each two of
/// its points, matching the curve and the way it goes at both, measured by
/// the distances between them, and halved until each is within `tolerance`
/// of the curve at its quarter points.
fn laid_along(f: &Node, p: &[f64], mut way: Vec<Along>, tolerance: f64, close: f64) -> Result<Shape, String> {
    loop {
        let mut cuts = vec![0.0];
        for w in way.windows(2) {
            cuts.push(cuts[cuts.len() - 1] + distance(w[0].0, w[1].0));
        }
        let pieces = way.len() - 1;
        let mut split = Vec::new();
        for i in 0..pieces {
            let piece = Hermite::new(cuts[i], cuts[i + 1], way[i], way[i + 1]);
            let wrong = pieces < FEWEST_PIECES
                || [0.25, 0.5, 0.75].iter().any(|&u| {
                    let (v, g) = slope(f, piece.point(u), p);
                    // Not within, whatever is not a number.
                    !(v.abs() <= tolerance * g[0].hypot(g[1]))
                });
            if wrong {
                split.push(i);
            }
        }
        if split.is_empty() {
            let span = cuts[cuts.len() - 1];
            return Ok(joined(&cuts, &way, span));
        }
        if pieces + split.len() > MOST_PIECES {
            return Err(
                "The equation bends too sharply between the curve's ends to follow closely; bring them nearer.".into(),
            );
        }
        for &i in split.iter().rev() {
            let piece = Hermite::new(cuts[i], cuts[i + 1], way[i], way[i + 1]);
            let goes = [way[i].1[0] + way[i + 1].1[0], way[i].1[1] + way[i + 1].1[1]];
            let middle = onto_curve(f, p, piece.point(0.5), close).and_then(|(q, g)| Some((q, going(g, goes)?)));
            let Some(middle) = middle else {
                return Err("The curve cannot be followed closely between its ends.".into());
            };
            way.insert(i + 1, middle);
        }
    }
}

fn over(
    s0: f64,
    s1: f64,
    name: &str,
    tolerance: f64,
    at: impl Fn(f64) -> ([f64; 2], [f64; 2]),
) -> Result<Shape, String> {
    let span = s1 - s0;
    if !(span.abs() > 1e-9) {
        return Err(format!("The curve's ends are at the same {name}, so the equation says nothing of what is between them."));
    }
    let mut cuts: Vec<f64> = (0..=FEWEST_PIECES).map(|i| s0 + span * i as f64 / FEWEST_PIECES as f64).collect();
    let mut known: Vec<([f64; 2], [f64; 2])> = cuts.iter().map(|&s| at(s)).collect();
    let bad = |point: &[f64; 2], slope: &[f64; 2]| !(point.iter().chain(slope).all(|v| v.is_finite()));
    loop {
        if let Some(i) = known.iter().position(|(point, slope)| bad(point, slope)) {
            return Err(format!("The equation has no value at {name} = {} between the curve's ends.", trimmed(cuts[i])));
        }
        // Each piece checked at its quarter points against the cubic.
        let mut split = Vec::new();
        for i in 0..cuts.len() - 1 {
            let piece = Hermite::new(cuts[i], cuts[i + 1], known[i], known[i + 1]);
            let wrong = [0.25, 0.5, 0.75].iter().any(|&u| {
                let s = cuts[i] + (cuts[i + 1] - cuts[i]) * u;
                let (truth, slope) = at(s);
                if bad(&truth, &slope) {
                    return true;
                }
                let drawn = piece.point(u);
                (drawn[0] - truth[0]).hypot(drawn[1] - truth[1]) > tolerance
            });
            if wrong {
                split.push(i);
            }
        }
        if split.is_empty() {
            break;
        }
        if cuts.len() - 1 + split.len() > MOST_PIECES {
            return Err(
                "The equation bends too sharply between the curve's ends to follow closely; bring them nearer.".into(),
            );
        }
        for &i in split.iter().rev() {
            let s = (cuts[i] + cuts[i + 1]) / 2.0;
            cuts.insert(i + 1, s);
            known.insert(i + 1, at(s));
        }
    }
    Ok(joined(&cuts, &known, span))
}

/// Pieces between `cuts` meeting with one slope, each cut's point and
/// slope `known`: a cubic B-spline whose inner knots each count twice, its
/// poles each end's and the two thirds between, `span` long.
fn joined(cuts: &[f64], known: &[([f64; 2], [f64; 2])], span: f64) -> Shape {
    let s0 = cuts[0];
    let mut poles = Vec::with_capacity(2 * cuts.len());
    for i in 0..cuts.len() - 1 {
        let piece = Hermite::new(cuts[i], cuts[i + 1], known[i], known[i + 1]);
        if i == 0 {
            poles.push(piece.b[0]);
        }
        poles.push(piece.b[1]);
        poles.push(piece.b[2]);
    }
    poles.push(known[known.len() - 1].0);
    let rising = span > 0.0;
    let mut knots: Vec<f64> = cuts.iter().map(|&s| if rising { s - s0 } else { s0 - s }).collect();
    // Exactly the length, so the last knot is not a hair off the span.
    *knots.last_mut().unwrap() = span.abs();
    let mut mults = vec![2; knots.len()];
    mults[0] = 4;
    *mults.last_mut().unwrap() = 4;
    Shape { degree: 3, poles, knots, mults }
}

/// Where `residuals` are least in the sense of their squares' sum, from
/// `start`, the unknowns `fixed` staying as they are: damped Gauss-Newton
/// steps, with slopes taken by small differences. For a handful of
/// unknowns, or a few dozen.
fn least_squares(start: &[f64], fixed: &[bool], residuals: impl Fn(&[f64]) -> Vec<f64>) -> Vec<f64> {
    let free: Vec<usize> = (0..start.len()).filter(|&i| !fixed.get(i).copied().unwrap_or(false)).collect();
    let mut p = start.to_vec();
    if free.is_empty() {
        return p;
    }
    let cost = |p: &[f64]| -> f64 {
        let total: f64 = residuals(p).iter().map(|r| r * r).sum();
        if total.is_finite() { total } else { f64::INFINITY }
    };
    let mut now = cost(&p);
    let mut damping = 1e-3;
    for _ in 0..100 {
        // The residuals' slopes along each free unknown.
        let r = residuals(&p);
        let mut slopes = vec![vec![0.0; r.len()]; free.len()];
        for (k, &i) in free.iter().enumerate() {
            let step = 1e-7 * p[i].abs().max(1.0);
            let mut q = p.clone();
            q[i] += step;
            for (j, moved) in residuals(&q).iter().enumerate().take(r.len()) {
                slopes[k][j] = (moved - r[j]) / step;
            }
        }
        let n = free.len();
        let mut normal = vec![vec![0.0; n + 1]; n];
        for a in 0..n {
            for b in 0..n {
                normal[a][b] = slopes[a].iter().zip(&slopes[b]).map(|(u, v)| u * v).sum();
            }
            normal[a][n] = -slopes[a].iter().zip(&r).map(|(u, v)| u * v).sum::<f64>();
        }
        let mut moved = false;
        while damping < 1e12 {
            let mut system = normal.clone();
            for (a, row) in system.iter_mut().enumerate() {
                row[a] += damping * (1.0 + row[a]);
            }
            let Some(step) = solve_dense(system) else { break };
            let mut q = p.clone();
            for (k, &i) in free.iter().enumerate() {
                q[i] += step[k];
            }
            let then = cost(&q);
            if then < now {
                let small = step.iter().zip(&free).all(|(d, &i)| d.abs() <= 1e-12 * (1.0 + p[i].abs()));
                p = q;
                now = then;
                damping = (damping / 4.0).max(1e-12);
                moved = !small;
                break;
            }
            damping *= 8.0;
        }
        if !moved || now < 1e-24 {
            break;
        }
    }
    p
}

fn trimmed(v: f64) -> String {
    let text = format!("{v:.6}");
    text.trim_end_matches('0').trim_end_matches('.').to_string()
}

/// The solution of `n` equations given as rows of `n + 1` (the last the
/// right-hand side), by elimination with the largest pivot; None when they
/// do not settle it.
fn solve_dense(mut rows: Vec<Vec<f64>>) -> Option<Vec<f64>> {
    let n = rows.len();
    for col in 0..n {
        let pivot = (col..n).max_by(|&a, &b| rows[a][col].abs().total_cmp(&rows[b][col].abs()))?;
        if !(rows[pivot][col].abs() > 1e-300) {
            return None;
        }
        rows.swap(col, pivot);
        for row in col + 1..n {
            let factor = rows[row][col] / rows[col][col];
            for k in col..=n {
                rows[row][k] -= factor * rows[col][k];
            }
        }
    }
    let mut out = vec![0.0; n];
    for col in (0..n).rev() {
        let sum: f64 = (col + 1..n).map(|k| rows[col][k] * out[k]).sum();
        out[col] = (rows[col][n] - sum) / rows[col][col];
    }
    out.iter().all(|v| v.is_finite()).then_some(out)
}

/// One cubic piece between `s0` and `s1`, as its four Bézier points.
struct Hermite {
    b: [[f64; 2]; 4],
}

impl Hermite {
    fn new(s0: f64, s1: f64, a: ([f64; 2], [f64; 2]), b: ([f64; 2], [f64; 2])) -> Hermite {
        let h = (s1 - s0) / 3.0;
        let ((p0, d0), (p1, d1)) = (a, b);
        Hermite {
            b: [p0, [p0[0] + h * d0[0], p0[1] + h * d0[1]], [p1[0] - h * d1[0], p1[1] - h * d1[1]], p1],
        }
    }

    fn point(&self, u: f64) -> [f64; 2] {
        let v = 1.0 - u;
        let w = [v * v * v, 3.0 * v * v * u, 3.0 * v * u * u, u * u * u];
        let mut out = [0.0; 2];
        for (weight, b) in w.iter().zip(&self.b) {
            out[0] += weight * b[0];
            out[1] += weight * b[1];
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_a_parabola() {
        let eq = parse("y = a*x^2 + c").unwrap();
        assert_eq!(eq.params, vec!["a", "c"]);
        assert!(matches!(eq.form, Form::Graph(_)));
        assert!((eq.residual(2.0, 9.0, &[2.0, 1.0])).abs() < 1e-12);
        let eq = parse("a x^2 + c = y");
        assert!(eq.is_err(), "{eq:?}");
        let eq = parse("2x^2 + c = y").unwrap();
        assert_eq!(eq.params, vec!["c"]);
        assert!(eq.residual(3.0, 19.0, &[1.0]).abs() < 1e-12);
        let eq = parse("x = k*sin(y/w)").unwrap();
        assert!(matches!(eq.form, Form::Sideways(_)));
        assert_eq!(eq.params, vec!["k", "w"]);
        let eq = parse("x^2/a^2 + y^2/b^2 = 1").unwrap();
        assert!(matches!(eq.form, Form::Implicit(_)));
        assert_eq!(eq.params, vec!["a", "b"]);
        assert!(parse("y = a*x^2 + c = 3").is_err());
        assert!(parse("y + 2").is_err());
        assert!(parse("y = log(x)").is_err());
        assert!(parse("y = frob(x)").is_err());
        assert!(parse("y == 2*x").is_ok());
        let eq = parse("y = h*cosh(x/h) - h").unwrap();
        assert_eq!(eq.params, vec!["h"]);
        let eq = parse("y = 1e3*x").unwrap();
        assert!(eq.params.is_empty());
    }

    #[test]
    fn a_cubic_is_laid_out_exactly() {
        let eq = parse("y = a*x^3 + c*x").unwrap();
        let p = [0.01, -0.5];
        let f = |x: f64| 0.01 * x * x * x - 0.5 * x;
        let shape = eq.shape([-10.0, f(-10.0)], [20.0, f(20.0)], &p, 1e-6, None, &[]).unwrap();
        assert_eq!(shape.knots.len(), FEWEST_PIECES + 1);
        assert_eq!(shape.poles.len(), 2 * FEWEST_PIECES + 2);
        assert_eq!(shape.mults.iter().sum::<usize>(), shape.poles.len() + 4);
        let poles = crate::sketch::Poles {
            degree: 3,
            poles: shape.poles.clone(),
            weights: vec![],
            knots: shape.knots.clone(),
            mults: shape.mults.clone(),
            periodic: false,
        };
        let flat = poles.flat().unwrap();
        for i in 0..=300 {
            let t = 30.0 * i as f64 / 300.0;
            let at = flat.at(t);
            assert!((at[1] - f(at[0])).abs() < 1e-9, "{at:?}");
            assert!((at[0] - (-10.0 + t)).abs() < 1e-9);
        }
    }

    #[test]
    fn a_sine_is_followed_closely_and_leftward() {
        let eq = parse("y = a*sin(x)").unwrap();
        let shape = eq.shape([10.0, 2.0 * 10f64.sin()], [0.0, 0.0], &[2.0], 1e-6, None, &[]).unwrap();
        let poles = crate::sketch::Poles {
            degree: 3,
            poles: shape.poles.clone(),
            weights: vec![],
            knots: shape.knots.clone(),
            mults: shape.mults.clone(),
            periodic: false,
        };
        let flat = poles.flat().unwrap();
        let mut worst: f64 = 0.0;
        for i in 0..=2000 {
            let t = 10.0 * i as f64 / 2000.0;
            let at = flat.at(t);
            worst = worst.max((at[1] - 2.0 * at[0].sin()).abs());
        }
        assert!(worst < 2e-6, "{worst}");
        assert!((shape.poles[0][0] - 10.0).abs() < 1e-12);
    }

    #[test]
    fn parameters_are_fitted_to_points_drawn() {
        let eq = parse("y = a*x^2 + c").unwrap();
        let p = eq.fit(&[[0.0, 1.0], [2.0, 3.0], [4.0, 9.0]], &[1.0, 1.0], &[false, false]);
        assert!((p[0] - 0.5).abs() < 1e-9 && (p[1] - 1.0).abs() < 1e-9, "{p:?}");
        let held = eq.fit(&[[0.0, 1.0], [2.0, 3.0]], &[1.0, 5.0], &[true, false]);
        assert!((held[0] - 1.0).abs() < 1e-12 && (held[1] - 0.0).abs() < 1e-6, "{held:?}");
        let eq = parse("y = a*sin(x/w)").unwrap();
        let p = eq.fit(
            &(0..12).map(|i| [i as f64, 3.0 * (i as f64 / 4.0).sin()]).collect::<Vec<_>>(),
            &[2.0, 3.5],
            &[false, false],
        );
        assert!((p[0] - 3.0).abs() < 1e-6 && (p[1] - 4.0).abs() < 1e-6, "{p:?}");
    }

    #[test]
    fn reads_a_curve_in_t() {
        let eq = parse("x = a*cos(t), y = b*sin(t)").unwrap();
        assert!(matches!(eq.form, Form::Parametric(..)));
        assert_eq!(eq.params, vec!["a", "b"]);
        assert_eq!(check("x = a*cos(t), y = b*sin(t)").unwrap().form, "parametric");
        let (at, slope) = eq.at(std::f64::consts::FRAC_PI_2, &[20.0, 10.0]).unwrap();
        assert!(at[0].abs() < 1e-12 && (at[1] - 10.0).abs() < 1e-12, "{at:?}");
        assert!((slope[0] + 20.0).abs() < 1e-12 && slope[1].abs() < 1e-12, "{slope:?}");
        // Either way round, either order, a semicolon between.
        let eq = parse("y = r*sin(t); r*cos(t) + h = x").unwrap();
        assert_eq!(eq.params, vec!["r", "h"]);
        assert!(eq.at(0.0, &[2.0, 1.0]).unwrap().0 == [3.0, 0.0]);
        assert!(parse("x = t, y = t^2, y = 3").is_err());
        assert!(parse("x = t, x = t^2").is_err());
        assert!(parse("x = y*t, y = t").unwrap_err().contains("cannot be on the right"));
        assert!(parse("x = a, y = b").unwrap_err().contains("point"));
        assert!(parse("x + t = 1, y = t").is_err());
        assert!(parse("x = t; y =").is_err());
        // In y = f(x), t is a parameter like any other.
        assert_eq!(parse("y = t*x").unwrap().params, vec!["t"]);
    }

    /// The curve laid out, by how far along its knots.
    fn flat(shape: &Shape) -> impl Fn(f64) -> [f64; 2] {
        let flat = crate::sketch::Poles {
            degree: 3,
            poles: shape.poles.clone(),
            weights: vec![],
            knots: shape.knots.clone(),
            mults: shape.mults.clone(),
            periodic: false,
        }
        .flat()
        .unwrap();
        move |u| flat.at(u)
    }

    #[test]
    fn a_cubic_in_t_is_laid_out_exactly_and_a_circle_closely() {
        let eq = parse("x = t^2, y = t^3 - t").unwrap();
        let f = |t: f64| [t * t, t * t * t - t];
        let shape = eq.shape(f(-1.5), f(2.0), &[], 1e-6, Some([-1.5, 2.0]), &[]).unwrap();
        assert_eq!(shape.knots.len(), FEWEST_PIECES + 1);
        let curve = flat(&shape);
        for i in 0..=200 {
            let u = 3.5 * i as f64 / 200.0;
            let (at, want) = (curve(u), f(-1.5 + u));
            assert!((at[0] - want[0]).hypot(at[1] - want[1]) < 1e-9, "{at:?} {want:?}");
        }
        // A quarter circle, within a millionth of the distance between its
        // ends, and backwards along t as well.
        let eq = parse("x = r*cos(t), y = r*sin(t)").unwrap();
        let half_pi = std::f64::consts::FRAC_PI_2;
        for ends in [[0.0, half_pi], [half_pi, 0.0]] {
            let (from, to) = (eq.at(ends[0], &[10.0]).unwrap().0, eq.at(ends[1], &[10.0]).unwrap().0);
            let shape = eq.shape(from, to, &[10.0], 1e-5, Some(ends), &[]).unwrap();
            assert_eq!(shape.poles[0], from);
            let curve = flat(&shape);
            for i in 0..=1000 {
                let at = curve(half_pi * i as f64 / 1000.0);
                assert!((at[0].hypot(at[1]) - 10.0).abs() < 2e-5, "{at:?}");
            }
        }
        // Where along t its ends are must be known.
        assert!(eq.shape([10.0, 0.0], [0.0, 10.0], &[10.0], 1e-5, None, &[]).is_err());
        assert!(eq.shape([10.0, 0.0], [10.0, 0.0], &[10.0], 1e-5, Some([1.0, 1.0]), &[]).is_err());
    }

    #[test]
    fn the_nearest_t_and_a_fit_along_t() {
        let half_pi = std::f64::consts::FRAC_PI_2;
        let eq = parse("x = a*cos(t), y = b*sin(t)").unwrap();
        let t = eq.nearest_t([0.0, 30.0], &[20.0, 10.0], -1.0, 3.0).unwrap();
        assert!((t - half_pi).abs() < 1e-9, "{t}");
        // Of two as near, the one nearer t = 0.
        let t = eq.nearest_t([20.0, 0.0], &[20.0, 10.0], WIDE.0, WIDE.1).unwrap();
        assert!(t.abs() < 1e-9, "{t}");
        // Kept within its range.
        let t = eq.nearest_t([0.0, 10.0], &[20.0, 10.0], 0.0, 1.0).unwrap();
        assert_eq!(t, 1.0);
        // Through three points of an ellipse, from a circle of one.
        let points: Vec<[f64; 2]> = [0.0, 0.7, half_pi].iter().map(|t: &f64| [20.0 * t.cos(), 10.0 * t.sin()]).collect();
        let (p, ts) = eq.fit_along(&points, &[1.0, 1.0], &[false, false], [None, None]);
        assert!((p[0] - 20.0).abs() < 1e-6 && (p[1] - 10.0).abs() < 1e-6, "{p:?} {ts:?}");
        assert!(ts[0].abs() < 1e-6 && (ts[1] - 0.7).abs() < 1e-6 && (ts[2] - half_pi).abs() < 1e-6, "{ts:?}");
        // An end's t held stays.
        let (_, ts) = eq.fit_along(&points, &[1.0, 1.0], &[false, false], [Some((0.0, true)), Some((1.0, false))]);
        assert_eq!(ts[0], 0.0);
        assert!((ts[2] - half_pi).abs() < 1e-6, "{ts:?}");
    }

    /// The largest distance from `f = 0` along a shape, measured as the
    /// value over its slope, and whether `keep` holds all along it.
    fn off_and_all(shape: &Shape, f: impl Fn(f64, f64) -> (f64, f64, f64), keep: impl Fn([f64; 2]) -> bool) -> (f64, bool) {
        let (at, span) = (flat(shape), *shape.knots.last().unwrap());
        let (mut worst, mut kept) = (0.0f64, true);
        for i in 0..=400 {
            let q = at(span * i as f64 / 400.0);
            let (v, gx, gy) = f(q[0], q[1]);
            worst = worst.max(v.abs() / gx.hypot(gy));
            kept &= keep(q);
        }
        (worst, kept)
    }

    #[test]
    fn an_ellipse_in_x_and_y_is_followed_between_its_ends_the_way_asked() {
        let eq = parse("2x^2 + y^2 = a").unwrap();
        assert!(matches!(eq.form, Form::Implicit(_)));
        assert_eq!(eq.params, ["a"]);
        let (from, to) = ([20.0, 0.0], [0.0, 800f64.sqrt()]);
        let ellipse = |x: f64, y: f64| (2.0 * x * x + y * y - 800.0, 4.0 * x, 2.0 * y);
        // The shorter way, a quarter, with nothing to say otherwise.
        let shape = eq.shape(from, to, &[800.0], 1e-6 * 28.3, None, &[]).unwrap();
        assert_eq!(shape.poles[0], from);
        assert_eq!(*shape.poles.last().unwrap(), to);
        let (off, kept) = off_and_all(&shape, ellipse, |q| q[0] > -1e-9 && q[1] > -1e-9);
        assert!(off < 1.5 * 1e-6 * 28.3 && kept, "{off}");
        // Round the other way, through a point given there.
        let shape = eq.shape(from, to, &[800.0], 1e-6 * 28.3, None, &[[-10.0, -24.5]]).unwrap();
        let (off, through) = off_and_all(&shape, ellipse, |q| !(q[0] < -19.0));
        assert!(off < 1.5 * 1e-6 * 28.3 && !through, "{off}");
        // Put halfway along, a point is near the middle, on the curve, and
        // found halfway again.
        let way = eq.way(from, to, &[800.0], &[]).unwrap();
        let half = eq.on_way_at(&way, 0.5, &[800.0]).unwrap();
        assert!((2.0 * half[0] * half[0] + half[1] * half[1] - 800.0).abs() < 1e-9 && half[0] > 9.0 && half[1] > 14.0, "{half:?}");
        assert!((share_of(&way, half).unwrap() - 0.5).abs() < 1e-12);
    }

    #[test]
    fn a_circle_in_x_and_y_is_followed_closely() {
        let eq = parse("x^2 + y^2 = r^2").unwrap();
        let shape = eq.shape([10.0, 0.0], [-6.0, 8.0], &[10.0], 1e-6 * 16.0, None, &[]).unwrap();
        let (off, kept) = off_and_all(&shape, |x, y| (x * x + y * y - 100.0, 2.0 * x, 2.0 * y), |q| q[1] > -1e-9);
        assert!(off < 2e-5, "{off}");
        assert!(kept);
    }

    #[test]
    fn a_curve_in_x_and_y_that_cannot_be_followed_says_why() {
        // The two halves of a hyperbola.
        let eq = parse("x^2 - y^2 = 1").unwrap();
        let error = eq.shape([1.0, 0.0], [-1.0, 0.0], &[], 1e-6, None, &[]).unwrap_err();
        assert!(error.contains("different pieces"), "{error}");
        // A cusp between the ends.
        let eq = parse("y^2 = x^3").unwrap();
        let error = eq.shape([1.0, 1.0], [1.0, -1.0], &[], 1e-6, None, &[]).unwrap_err();
        assert!(error.contains("comes to a point"), "{error}");
        // Through a crossing it goes straight on.
        let eq = parse("x^2 = y^2").unwrap();
        let shape = eq.shape([-1.0, -1.0], [2.0, 2.0], &[], 1e-6, None, &[]).unwrap();
        let (at, span) = (flat(&shape), *shape.knots.last().unwrap());
        for i in 0..=100 {
            let q = at(span * i as f64 / 100.0);
            assert!((q[0] - q[1]).abs() < 1e-6, "{q:?}");
        }
    }

    #[test]
    fn a_curve_with_no_value_between_its_ends_says_so() {
        let eq = parse("y = 1/x").unwrap();
        let error = eq.shape([-1.0, -1.0], [1.0, 1.0], &[], 1e-6, None, &[]).unwrap_err();
        assert!(error.contains("no value"), "{error}");
    }
}
