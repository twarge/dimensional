// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! Named values: Calcium text that says `peg diameter = 5 mm`, and the
//! numbers that fields which mention those names come to.
//!
//! The text is in scopes, each inside another or inside none: a document's
//! values, and a part's, which add to and override the document's. A scope
//! is its parent's environment with its own text read into it, so a name
//! defined again is the inner one from there in — and, because Calcium keeps
//! a definition unevaluated, so is everything the outer scope worked out
//! from it.
//!
//! Calcium leaves a name it does not know as a symbol and says nothing of a
//! value defined in terms of itself. Both are mistakes in a model, so both
//! are looked for: whatever is left in an answer that is neither a number
//! nor a unit is one or the other.
//!
//! All of that is Calcium's own, in `calcium_core::host`, which is there for
//! an application that keeps Calcium documents of its own. What is here is
//! the JSON the app asks in and is told in, and which lines are sentences
//! where Calcium would take the hyphen in one for a minus (`Read`).

use std::borrow::Cow;

use calcium_core::check::outside_code_spans;
use calcium_core::doc::{self, BlockKind};
use calcium_core::host::{self, Shadow, Supplied, Workspace};
use serde::{Deserialize, Serialize};

use crate::Outcome;

#[derive(Deserialize)]
struct Ask {
    #[serde(default)]
    scopes: Vec<ScopeAsked>,
    #[serde(default)]
    formulas: Vec<FormulaAsked>,
    /// What the model measures of itself, by name: read by the values and
    /// by a drawing's words, and never by a number of the model.
    #[serde(default)]
    measured: Vec<MeasuredAsked>,
    /// Calculations to be written out as text, as a note on a drawing has
    /// them between braces.
    #[serde(default)]
    shows: Vec<ShowAsked>,
    /// Asked in place of the rest: a name changed wherever it is written.
    #[serde(default)]
    rename: Option<RenameAsked>,
    /// Asked in place of the rest: a number written into a definition.
    #[serde(default)]
    set: Option<SetAsked>,
    /// Whether each scope's reply says how its lines are to be colored,
    /// as Calcium's editor colors them: for the text as it is typed.
    #[serde(default)]
    colors: bool,
    /// Whether each scope's reply has its text with every answer written in
    /// after its `=>`, as the scope has it: what is kept in the document.
    #[serde(default)]
    rewrite: bool,
    /// Names that would finish what is being typed on a line of a scope.
    #[serde(default)]
    completions: Vec<CompletionAsked>,
    /// Asked in place of the rest: a text with its answers taken out.
    #[serde(default)]
    strip: Option<String>,
    /// Asked in place of the rest: the name at a place in a line.
    #[serde(default)]
    name_at: Option<NameAtAsked>,
}

#[derive(Deserialize)]
struct CompletionAsked {
    scope: usize,
    /// The line being typed on, from 0: names defined below it are not
    /// offered.
    line: usize,
    prefix: String,
}

#[derive(Serialize)]
struct CompletionTold {
    name: String,
    /// What it comes to there; empty when it says nothing a name does not.
    value: String,
    /// Whether it is Calcium's own: a unit, a constant or a function.
    builtin: bool,
}

#[derive(Deserialize)]
struct NameAtAsked {
    line: String,
    /// In UTF-16, as a text view counts.
    offset: usize,
}

#[derive(Serialize)]
struct NameAtTold {
    #[serde(skip_serializing_if = "Option::is_none")]
    name: Option<String>,
}

#[derive(Serialize)]
struct StripTold {
    text: String,
}

#[derive(Deserialize)]
struct MeasuredAsked {
    /// What to call it, the first of these that can be a name.
    names: Vec<String>,
    /// What it is, as Calcium would be told: `1963.5 mm^3`. None when it
    /// is not known, and `why` says why not.
    #[serde(default)]
    text: Option<String>,
    #[serde(default)]
    why: Option<String>,
}

#[derive(Serialize)]
struct MeasuredTold {
    name: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    value: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

#[derive(Deserialize)]
struct ShowAsked {
    scope: usize,
    text: String,
}

#[derive(Serialize, Default)]
struct ShowTold {
    /// What it comes to, as Calcium writes an answer.
    #[serde(skip_serializing_if = "Option::is_none")]
    text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

#[derive(Deserialize)]
struct RenameAsked {
    from: String,
    to: String,
    /// Texts of values, and calculations of fields, that may mention it.
    #[serde(default)]
    texts: Vec<String>,
    #[serde(default)]
    formulas: Vec<String>,
}

#[derive(Serialize)]
struct RenameTold {
    texts: Vec<String>,
    formulas: Vec<String>,
}

#[derive(Deserialize)]
struct SetAsked {
    text: String,
    /// The line the value is defined on, from 0.
    line: usize,
    /// The number it is to be, of `unit`: the unit of the field it drives.
    value: f64,
    unit: String,
}

#[derive(Serialize)]
struct SetTold {
    text: String,
}

#[derive(Deserialize)]
struct ScopeAsked {
    text: String,
    /// The scope it is in, which comes before it in the list.
    #[serde(default)]
    parent: Option<usize>,
}

#[derive(Deserialize)]
struct FormulaAsked {
    scope: usize,
    text: String,
    /// What it has to come to a number of; empty for a plain number.
    unit: String,
}

#[derive(Serialize, Default)]
struct Reply {
    scopes: Vec<ScopeTold>,
    formulas: Vec<FormulaTold>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    shows: Vec<ShowTold>,
    /// What the model measures, by the names they were given.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    measured: Vec<MeasuredTold>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    completions: Vec<Vec<CompletionTold>>,
}

#[derive(Serialize, Default)]
struct ScopeTold {
    names: Vec<NameTold>,
    /// The values of the scopes around it that it has not defined again,
    /// each as it comes out here: one worked out from a name this scope
    /// overrides is not what it is outside.
    inherited: Vec<InheritedTold>,
    answers: Vec<AnswerTold>,
    problems: Vec<ProblemTold>,
    /// When colors are asked for: each line's tokens, `[offset, length,
    /// class]` in UTF-16 with Calcium's names for the classes ("num",
    /// "def", …), none for prose; and what each line is.
    #[serde(skip_serializing_if = "Option::is_none")]
    tokens: Option<Vec<Vec<(usize, usize, &'static str)>>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    lines: Option<Vec<LineTold>>,
    /// When asked: its text with the answers written in.
    #[serde(skip_serializing_if = "Option::is_none")]
    rewritten: Option<String>,
}

/// What a line is, as Calcium reads it, and where its comment starts.
#[derive(Serialize)]
struct LineTold {
    kind: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    comment: Option<usize>,
}

#[derive(Serialize)]
struct NameTold {
    name: String,
    /// The line of its definition, from 0: the last, when there are several.
    line: usize,
    /// What it comes to, as Calcium writes it.
    value: String,
    /// The values of this scope and those around it that it is worked out
    /// from directly.
    uses: Vec<String>,
    /// "unit" when it takes the name of a unit or a constant of Calcium's,
    /// "measured" when it says for itself what the model measures, "outer"
    /// when it overrides a value of a scope around this one.
    #[serde(skip_serializing_if = "Option::is_none")]
    shadows: Option<&'static str>,
    /// Whether it is a number, alone or of a unit: what a drag can write to.
    plain: bool,
    /// Why it comes to nothing, when it does.
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

#[derive(Serialize)]
struct InheritedTold {
    name: String,
    value: String,
}

#[derive(Serialize)]
struct AnswerTold {
    line: usize,
    text: String,
    error: bool,
    /// Where on its line the answer is written, in UTF-16: from just past
    /// the arrow to the end of whatever answer is there now. An editor
    /// replaces exactly this, and takes exactly this out again.
    start: usize,
    end: usize,
}

#[derive(Serialize)]
struct ProblemTold {
    line: usize,
    message: String,
}

#[derive(Serialize, Default)]
struct FormulaTold {
    #[serde(skip_serializing_if = "Option::is_none")]
    value: Option<f64>,
    /// How far over and under that it may be, in the same unit, when what
    /// it is worked out from says: `wall = 5 ± 0.1 mm`, and `2 wall` is 10
    /// and `[0.2, 0.2]`.
    #[serde(skip_serializing_if = "Option::is_none")]
    tolerance: Option<[f64; 2]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    /// The values it mentions.
    uses: Vec<String>,
}

/// Reads the scopes and works the formulas out. See the module's comment
/// and `dm_values`.
pub(crate) fn values_json(json: &str) -> Outcome<String> {
    let ask: Ask = serde_json::from_str(json).map_err(|e| format!("The values could not be read: {e}"))?;
    if let Some(rename) = &ask.rename {
        let read: Vec<Read> = rename.texts.iter().map(|text| Read::new(text)).collect();
        let texts: Vec<String> = read.iter().map(|read| read.text.to_string()).collect();
        let renamed = host::rename(&rename.from, &rename.to, &texts, &rename.formulas)?;
        let texts = read.iter().zip(renamed.texts).map(|(read, text)| read.as_written(text)).collect();
        return reply(&RenameTold { texts, formulas: renamed.expressions });
    }
    if let Some(set) = &ask.set {
        return reply(&SetTold { text: host::set_number(&set.text, set.line, set.value, &set.unit)? });
    }
    if let Some(text) = &ask.strip {
        let read = Read::new(text);
        return reply(&StripTold { text: read.as_written(doc::strip_answers(&read.text)) });
    }
    if let Some(at) = &ask.name_at {
        return reply(&NameAtTold { name: host::name_at(&at.line, at.offset) });
    }

    // What the model measures, defined before anything of the document's.
    let supplied: Vec<Supplied> = ask
        .measured
        .iter()
        .map(|asked| Supplied {
            names: asked.names.clone(),
            value: match (&asked.text, &asked.why) {
                (Some(text), _) => Ok(text.clone()),
                (None, Some(why)) => Err(why.clone()),
                (None, None) => Err(format!(
                    "{} is not known.",
                    asked.names.iter().find(|name| host::is_name(name)).map_or("It", String::as_str)
                )),
            },
        })
        .collect();
    let mut workspace = Workspace::new(&supplied);
    let mut told = Reply {
        measured: workspace
            .supplied()
            .iter()
            .map(|supplied| MeasuredTold {
                name: supplied.name.clone(),
                value: supplied.value.clone().ok(),
                error: supplied.value.clone().err(),
            })
            .collect(),
        ..Reply::default()
    };

    for asked in &ask.scopes {
        let read = Read::new(&asked.text);
        let scope = workspace.read(&read.text, asked.parent)?;
        let report = workspace.report(scope).expect("the scope was just read");
        told.scopes.push(ScopeTold {
            names: report
                .names
                .iter()
                .map(|name| NameTold {
                    name: name.name.clone(),
                    line: name.line,
                    value: name.value.clone(),
                    uses: name.uses.clone(),
                    shadows: name.shadows.map(|shadow| match shadow {
                        Shadow::Builtin => "unit",
                        Shadow::Supplied => "measured",
                        Shadow::Outer => "outer",
                    }),
                    plain: name.plain,
                    error: name.error.clone(),
                })
                .collect(),
            inherited: report
                .inherited
                .iter()
                .map(|value| InheritedTold { name: value.name.clone(), value: value.value.clone() })
                .collect(),
            answers: report
                .answers
                .iter()
                .map(|answer| AnswerTold {
                    line: answer.line,
                    text: if answer.is_error {
                        explained(answer.text.clone(), asked.text.lines().nth(answer.line).unwrap_or(""))
                    } else {
                        answer.text.clone()
                    },
                    error: answer.is_error,
                    start: answer.span_utf16.0,
                    end: answer.span_utf16.1,
                })
                .collect(),
            problems: report
                .problems
                .iter()
                .map(|problem| ProblemTold {
                    line: problem.line,
                    message: explained(problem.message.clone(), asked.text.lines().nth(problem.line).unwrap_or("")),
                })
                .collect(),
            tokens: ask.colors.then(|| {
                doc::tokens(&read.text)
                    .into_iter()
                    .map(|line| line.into_iter().map(|span| (span.offset, span.length, class(span.class))).collect())
                    .collect()
            }),
            lines: ask.colors.then(|| {
                doc::line_info(&read.text)
                    .into_iter()
                    .map(|line| LineTold {
                        kind: match line.kind {
                            BlockKind::Heading => "heading",
                            BlockKind::Code => "code",
                            BlockKind::Prose => "prose",
                            BlockKind::Raw => "raw",
                        },
                        comment: line.comment,
                    })
                    .collect()
            }),
            rewritten: if ask.rewrite { workspace.rewrite(scope).map(|text| read.as_written(text)) } else { None },
        });
    }

    // The formulas, a scope's worth at a time.
    told.formulas = ask
        .formulas
        .iter()
        .map(|formula| FormulaTold {
            error: (formula.scope >= workspace.len()).then(|| "It is in no scope.".into()),
            ..FormulaTold::default()
        })
        .collect();
    for scope in 0..workspace.len() {
        let places: Vec<usize> = (0..ask.formulas.len()).filter(|&place| ask.formulas[place].scope == scope).collect();
        if places.is_empty() {
            continue;
        }
        let asks: Vec<(&str, &str)> =
            places.iter().map(|&place| (ask.formulas[place].text.as_str(), ask.formulas[place].unit.as_str())).collect();
        for (place, calculation) in places.into_iter().zip(workspace.calculations(scope, &asks)) {
            let formula = &mut told.formulas[place];
            formula.uses = calculation.uses;
            match (calculation.supplied, calculation.value) {
                // What was measured from the model cannot set it.
                (Some(name), _) => {
                    formula.error = Some(format!("{name} is measured from the model, and the model cannot be set by it."))
                }
                (None, Ok(value)) => {
                    formula.value = Some(value);
                    formula.tolerance = calculation.uncertainty.map(|(over, under)| [over, under]);
                }
                (None, Err(why)) => formula.error = Some(explained(why, &ask.formulas[place].text)),
            }
        }
    }
    for show in &ask.shows {
        told.shows.push(match workspace.written_out(show.scope, &show.text) {
            Ok(text) => ShowTold { text: Some(text), error: None },
            Err(why) => ShowTold { text: None, error: Some(explained(why, &show.text)) },
        });
    }
    for asked in &ask.completions {
        told.completions.push(
            workspace
                .completions(asked.scope, asked.line, &asked.prefix)
                .into_iter()
                .map(|offered| CompletionTold { name: offered.name, value: offered.value, builtin: !offered.from_document })
                .collect(),
        );
    }
    reply(&told)
}

/// A text as Calcium is given it to read, so that a sentence in it is one.
///
/// Calcium takes a line at the margin for a calculation when it has an
/// operator anywhere in it and does not end as a sentence does. The hyphen
/// of `A broad-area diode` is then a minus: the comma after it cannot be
/// read, and the values set in below the line are taken for more of it and
/// never defined. A line that ends in a full stop is prose to Calcium
/// whatever is in it, so each line that is a sentence (`is_sentence`) is
/// given one, at its end, where it moves nothing else on the line and no
/// line; and what is written back has the line as it was.
struct Read<'a> {
    written: &'a str,
    text: Cow<'a, str>,
}

impl<'a> Read<'a> {
    fn new(written: &'a str) -> Self {
        if !written.split('\n').any(is_sentence) {
            return Read { written, text: Cow::Borrowed(written) };
        }
        let lines: Vec<Cow<str>> = written
            .split('\n')
            .map(|line| if is_sentence(line) { Cow::Owned(format!("{line}.")) } else { Cow::Borrowed(line) })
            .collect();
        Read { written, text: Cow::Owned(lines.join("\n")) }
    }

    /// `text`, which Calcium made of this one line for line, with the
    /// sentences as they were written.
    fn as_written(&self, text: String) -> String {
        if matches!(self.text, Cow::Borrowed(_)) {
            return text;
        }
        let mut written = self.written.split('\n');
        text.split('\n')
            .map(|line| written.next().filter(|was| is_sentence(was)).unwrap_or(line))
            .collect::<Vec<_>>()
            .join("\n")
    }
}

/// Whether a line at the margin is a sentence for all that Calcium sees an
/// operator in it: it defines nothing and asks for nothing, and what looks
/// like an operator is how words are written. A hyphen or a slash is
/// between two words, `broad-area`, `N-BK7`, `and/or`, and a parenthesis
/// opens after a space, `(see below)`, where a function's would touch its
/// name. A minus with spaces round it is a minus, and a line that starts
/// with `@` is a directive, `@fr-FR`. What is in backquotes is spoken of
/// and not asked for, as Calcium has it.
fn is_sentence(line: &str) -> bool {
    if line.starts_with(|c: char| c == '@' || c.is_whitespace()) {
        return false;
    }
    let line = outside_code_spans(line);
    if line.contains(['=', '+', '*', '^', '⇒']) || line.contains("#?") {
        return false;
    }
    let mut any = false;
    for (at, sign) in line.match_indices(['-', '/', '(']) {
        let before = line[..at].chars().next_back();
        let after = line[at + sign.len()..].chars().next();
        any = true;
        let is_written = match (sign, before, after) {
            ("(", before, _) => before.is_none_or(char::is_whitespace),
            (_, Some(before), Some(after)) => {
                before.is_alphanumeric() && after.is_alphanumeric() && (before.is_alphabetic() || after.is_alphabetic())
            }
            _ => false,
        };
        if !is_written {
            return false;
        }
    }
    any
}

/// What Calcium says is wrong with `text`, and why, where it is `in` to a
/// power: Calcium reads `in` before a `^` as the word that converts, and
/// says only that the input was unexpected. The way round it is the
/// unit's other name. Any other message is Calcium's as it is.
pub(crate) fn explained(message: String, text: &str) -> String {
    let at = text.match_indices("in^").map(|(at, _)| at).find(|&at| {
        let before = text[..at].chars().next_back();
        let after = text[at + 3..].chars().next();
        !before.is_some_and(|c| c.is_alphanumeric() || c == '_')
            && after.is_some_and(|c| c.is_ascii_digit() || c == '-')
    });
    let Some(at) = at else { return message };
    let power: String = text[at + 3..].chars().take(1).chain(text[at + 4..].chars().take_while(char::is_ascii_digit)).collect();
    format!("Calcium cannot read in^{power}, a power of inches: write inch^{power}.")
}

fn reply(told: &impl Serialize) -> Outcome<String> {
    serde_json::to_string(told).map_err(|e| e.to_string())
}

/// Calcium's name for a class of token, as its own editor knows it.
fn class(class: doc::TokenClass) -> &'static str {
    match class {
        doc::TokenClass::Number => "num",
        doc::TokenClass::Str => "str",
        doc::TokenClass::Operator => "op",
        doc::TokenClass::Keyword => "kw",
        doc::TokenClass::Function => "fn",
        doc::TokenClass::Definition => "def",
        doc::TokenClass::Name => "name",
        doc::TokenClass::Directive => "dir",
    }
}
