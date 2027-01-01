//! Pushdown automata over matches: nesting, strings, escapes, comments.
//!
//! `lean/Findchars/Vpa/Pushdown.lean` proves [`Table::run`] correct for every
//! automaton. Changing it therefore requires rechecking the proof.

use std::hint::select_unpredictable;

use crate::error::BuildError;
use crate::matches::Matches;

/// Deepest nesting an [`Automaton`] can follow.
pub const MAX_DEPTH: usize = 1024;
const MAX_STATES: usize = 64;
const MAX_SYMBOLS: usize = 16;

/// A pushdown automaton that reads the matches of a scan in order.
///
/// It knows where it is (a *state*, such as "in a string") and what is open (a
/// *stack* of symbols, up to [`MAX_DEPTH`]). Each [`Rule`] says what happens at
/// a target in a state: change the state, push or pop a symbol, discard the
/// match. Every visibly pushdown automaton over the targets can be written this
/// way, with at most 64 states and 16 symbols.
///
/// - At a target without a rule the automaton stops, and [`Matches::ending`]
///   says where. Matches before that offset remain.
/// - A byte that is no target changes nothing, unless [`Rule::otherwise`] or
///   [`Rule::plain`] says so.
/// - States, symbols and targets are names. States and symbols need no
///   declaration.
///
/// # Example: TOML-like brackets, strings and escaped quotes
///
/// ```
/// use findchars::{Automaton, Ending, Engine, Matches, Rule};
///
/// # fn main() -> Result<(), findchars::BuildError> {
/// let engine = Engine::builder()
///     .bytes("open", b"[")
///     .bytes("close", b"]")
///     .bytes("comma", b",")
///     .bytes("quote", b"\"")
///     .automaton(Automaton::new("value", [
///         Rule::on("value", "open").push("list"),
///         Rule::on("value", "close").pop("list"),
///         Rule::on("value", "comma"),
///         Rule::on("value", "quote").to("string"),
///         Rule::on("string", "quote").to("value"),
///         Rule::otherwise("string").discard(),
///     ]))
///     .build()?;
///
/// let mut matches = Matches::new();
/// engine.find(br#"["a,b",[1]]"#, &mut matches);
/// assert_eq!(matches.positions(), [0, 1, 5, 6, 7, 9, 10]);
/// let value = engine.state("value").unwrap();
/// assert_eq!(matches.ending(), Some(Ending::Finished { state: value, depth: 0 }));
///
/// engine.find(b"[1]]", &mut matches); // one bracket too many
/// assert_eq!(matches.ending(), Some(Ending::Unexpected { position: 3 }));
/// # Ok(())
/// # }
/// ```
#[derive(Debug, Clone)]
pub struct Automaton {
    start: String,
    rules: Vec<Rule>,
}

impl Automaton {
    /// An automaton that begins every scan in state `start` with an empty stack.
    pub fn new(start: &str, rules: impl IntoIterator<Item = Rule>) -> Self {
        Self {
            start: start.to_owned(),
            rules: rules.into_iter().collect(),
        }
    }
}

/// What an [`Automaton`] does in one state at one target.
///
/// Without further calls, a rule keeps the match and changes nothing.
#[derive(Debug, Clone)]
#[must_use = "pass the rule to Automaton::new()"]
pub struct Rule {
    state: String,
    on: On,
    to: Option<String>,
    when: When,
    push: Option<String>,
    keep: bool,
    /// Two calls that exclude each other.
    conflict: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum On {
    Target(String),
    Otherwise,
    Plain,
}

/// Condition on the stack.
#[derive(Debug, Clone, PartialEq, Eq)]
enum When {
    Always,
    Empty,
    /// The symbol on top, which the rule then pops.
    Top(String),
}

impl Rule {
    fn new(state: &str, on: On) -> Self {
        Self {
            state: state.to_owned(),
            on,
            to: None,
            when: When::Always,
            push: None,
            keep: true,
            conflict: false,
        }
    }

    /// A rule for `target` in `state`.
    pub fn on(state: &str, target: &str) -> Self {
        Self::new(state, On::Target(target.to_owned()))
    }

    /// A rule for everything in `state` that has no rule of its own: the other
    /// targets, and all bytes that are no target.
    pub fn otherwise(state: &str) -> Self {
        Self::new(state, On::Otherwise)
    }

    /// A rule for bytes in `state` that are no target. Takes precedence over
    /// [`otherwise`](Self::otherwise).
    pub fn plain(state: &str) -> Self {
        Self::new(state, On::Plain)
    }

    /// Continues in another state.
    pub fn to(mut self, state: &str) -> Self {
        self.to = Some(state.to_owned());
        self
    }

    /// Pushes a symbol.
    pub fn push(mut self, symbol: &str) -> Self {
        self.conflict |= self.push.is_some() || matches!(self.when, When::Top(_));
        self.push = Some(symbol.to_owned());
        self
    }

    /// Pops a symbol. The rule only applies while that symbol is on top, so a
    /// target may have one such rule for each symbol.
    pub fn pop(mut self, symbol: &str) -> Self {
        self.conflict |= self.push.is_some() || self.when != When::Always;
        self.when = When::Top(symbol.to_owned());
        self
    }

    /// Applies the rule only while the stack is empty.
    pub fn if_empty(mut self) -> Self {
        self.conflict |= self.when != When::Always;
        self.when = When::Empty;
        self
    }

    fn target_state(&self) -> &str {
        self.to.as_ref().unwrap_or(&self.state)
    }

    /// Does not report the match.
    pub fn discard(mut self) -> Self {
        self.keep = false;
        self
    }
}

/// How an [`Automaton`] ended a scan. See [`Matches::ending`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Ending {
    /// It read the whole input.
    Finished {
        /// The last state, as returned by [`Engine::state`](crate::Engine::state).
        state: usize,
        /// How many symbols were still on the stack.
        depth: usize,
    },
    /// No rule applied to the match at this offset.
    Unexpected {
        /// Byte offset of the match.
        position: usize,
    },
    /// A rule pushed more than [`MAX_DEPTH`] symbols at this offset.
    TooDeep {
        /// Byte offset of the match.
        position: usize,
    },
}

/// What a step does besides leading to the next row.
#[derive(Clone, Copy)]
struct Effect {
    /// The top of this entry's own row, as the distance from the first row of its
    /// state. A push saves it.
    below: u16,
    /// Change of the stack's height.
    depth: i8,
    verdict: Verdict,
}

#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
enum Verdict {
    Discard = 0,
    Keep = 1,
    Reject = 2,
}

/// The entries for one kind of match.
///
/// A row is a state and a top of the stack (0 if empty, else symbol + 1). It has
/// one entry per lane value, where value 0 is a byte that is no target. Rows are
/// identified by the index of their first entry.
struct Entries {
    /// The next row. After a pop, the popped value is still to be added.
    rows: Vec<u32>,
    effects: Vec<Effect>,
}

/// An automaton as tables.
///
/// Each step needs the row that the one before found, so the loop is as fast as
/// this chain: one addition and one load. All else is precomputed or apart.
pub(crate) struct Table {
    /// For a match right after the previous one, and for a match with other bytes
    /// in between. The second includes what the first such byte does.
    entries: [Entries; 2],
    /// Entries per row.
    width: usize,
    /// Rows per state.
    tops: usize,
    /// Whether a second byte that is no target can change the state again.
    chained: bool,
    pub(crate) states: Vec<String>,
}

fn invalid(reason: String) -> BuildError {
    BuildError::InvalidAutomaton { reason }
}

/// The index of `name`, which is added if it is new.
fn intern(names: &mut Vec<String>, name: &str) -> usize {
    names.iter().position(|n| n == name).unwrap_or_else(|| {
        names.push(name.to_owned());
        names.len() - 1
    })
}

impl Automaton {
    pub(crate) fn compile(&self, targets: &[&str]) -> Result<Table, BuildError> {
        let mut states = vec![self.start.clone()];
        let mut symbols = Vec::new();
        if !self.rules.iter().any(|r| r.state == self.start) {
            return Err(invalid(format!(
                "the start state '{}' has no rules; check the spelling",
                self.start
            )));
        }
        for (i, rule) in self.rules.iter().enumerate() {
            intern(&mut states, &rule.state);
            if let When::Top(symbol) = &rule.when {
                intern(&mut symbols, symbol);
            }
            if let Some(symbol) = &rule.push {
                intern(&mut symbols, symbol);
            }
            self.check(i, rule, targets)?;
        }
        if states.len() > MAX_STATES || symbols.len() > MAX_SYMBOLS {
            return Err(invalid(format!(
                "{} states and {} stack symbols, but at most {MAX_STATES} and {MAX_SYMBOLS} are \
                 possible",
                states.len(),
                symbols.len()
            )));
        }
        let (width, tops) = (targets.len() + 1, symbols.len() + 1);
        let name = |names: &[String], i: usize| i.checked_sub(1).map(|i| names[i].clone());
        let index =
            |names: &[String], name: &str| names.iter().position(|n| n == name).expect("interned");
        // The state after a byte that is no target.
        let plain: Vec<usize> = states
            .iter()
            .map(|state| match self.select(state, None, None) {
                Some(rule) => index(&states, rule.target_state()),
                None => index(&states, state),
            })
            .collect();
        let entry = |gap: bool, i: usize| {
            let (state, top, lane) = (i / width / tops, i / width % tops, i % width);
            let state = if gap { plain[state] } else { state };
            let on = lane.checked_sub(1).map(|t| targets[t]);
            let rule = self.select(&states[state], name(&symbols, top).as_deref(), on);
            // The next state, the next top, and the change of height.
            let (to, next, depth) = match rule {
                None => (state, top, 0),
                Some(rule) => {
                    let to = index(&states, rule.target_state());
                    match (&rule.push, &rule.when) {
                        (Some(symbol), _) => (to, index(&symbols, symbol) + 1, 1),
                        (None, When::Top(_)) => (to, 0, -1),
                        (None, _) => (to, top, 0),
                    }
                }
            };
            let effect = Effect {
                below: (top * width) as u16,
                depth,
                verdict: match rule {
                    None if lane != 0 => Verdict::Reject,
                    Some(rule) if !rule.keep => Verdict::Discard,
                    _ => Verdict::Keep,
                },
            };
            (((to * tops + next) * width) as u32, effect)
        };
        let entries = [false, true].map(|gap| {
            let (rows, effects) = (0..states.len() * tops * width)
                .map(|i| entry(gap, i))
                .unzip();
            Entries { rows, effects }
        });
        Ok(Table {
            entries,
            width,
            tops,
            chained: plain.iter().any(|&p| plain[p] != p),
            states,
        })
    }

    /// The rule that applies, if any. `on` is `None` at a byte that is no target.
    fn select(&self, state: &str, top: Option<&str>, on: Option<&str>) -> Option<&Rule> {
        let find = |wanted: &dyn Fn(&Rule) -> bool| {
            self.rules.iter().find(|r| r.state == state && wanted(r))
        };
        let Some(target) = on else {
            return find(&|r| r.on == On::Plain).or_else(|| find(&|r| r.on == On::Otherwise));
        };
        let here = |r: &Rule| matches!(&r.on, On::Target(t) if t == target);
        find(&|r| {
            here(r)
                && match &r.when {
                    When::Always => false,
                    When::Empty => top.is_none(),
                    When::Top(symbol) => top == Some(symbol.as_str()),
                }
        })
        .or_else(|| find(&|r| here(r) && r.when == When::Always))
        .or_else(|| find(&|r| r.on == On::Otherwise))
    }

    fn check(&self, index: usize, rule: &Rule, targets: &[&str]) -> Result<(), BuildError> {
        let state = &rule.state;
        let place = match &rule.on {
            On::Target(target) => {
                if !targets.contains(&target.as_str()) {
                    return Err(BuildError::UnknownTarget {
                        name: target.clone(),
                    });
                }
                format!("the rule for '{target}' in state '{state}'")
            }
            On::Otherwise => format!("the rule for everything else in state '{state}'"),
            On::Plain => format!("the rule for plain bytes in state '{state}'"),
        };
        if rule.conflict {
            return Err(invalid(format!(
                "{place} uses more than one of push(), pop() and if_empty(); write one rule for \
                 each case"
            )));
        }
        if !matches!(rule.on, On::Target(_)) && (rule.push.is_some() || rule.when != When::Always) {
            return Err(invalid(format!(
                "{place} uses the stack; only rules for a target can"
            )));
        }
        if self.rules[..index]
            .iter()
            .any(|r| r.state == *state && r.on == rule.on && r.when == rule.when)
        {
            return Err(invalid(format!(
                "{place} exists twice for the same case; remove one"
            )));
        }
        if let Some(to) = &rule.to
            && !self.rules.iter().any(|r| r.state == *to)
        {
            return Err(invalid(format!(
                "{place} leads to state '{to}', which has no rules; check the spelling, or add \
                 one such as otherwise(\"{to}\")"
            )));
        }
        Ok(())
    }
}

impl Table {
    /// Runs over all matches of an input of `len` bytes, removes the discarded
    /// ones in place and records the ending. Writing never overtakes reading,
    /// because `kept <= i`.
    pub(crate) fn run(&self, matches: &mut Matches, len: usize) {
        let (positions, lanes) = matches.parts();
        let count = positions.len();
        let lanes = &mut lanes[..count];
        // stack[d] is what was below the symbol at height d. Every step writes
        // above the top, but only a push moves the top there.
        let mut stack = [0u16; MAX_DEPTH + 2];
        let [adjacent, gap] = &self.entries;
        let mut depth = 0;
        let mut row = 0;
        let mut next = 0; // the first byte not read yet
        let mut kept = 0;
        for i in 0..count {
            let (position, lane) = (positions[i], lanes[i]);
            let plain = position - next;
            if self.chained && plain > 1 {
                row = self.skip(row, plain - 1);
            }
            next = position + 1;
            // Whether there is a gap is hard to predict, so this must not be a branch.
            let entries = select_unpredictable(plain != 0, gap, adjacent);
            let entry = row + lane as usize;
            row = entries.rows[entry] as usize;
            let effect = entries.effects[entry];
            // Pops are rare enough to predict. A load at every step would have to
            // wait for the store of the one before.
            if effect.depth < 0 {
                row += stack[depth] as usize;
            }
            stack[depth + 1] = effect.below;
            depth = depth.wrapping_add_signed(effect.depth as isize);
            let rejected = effect.verdict == Verdict::Reject;
            if rejected | (depth > MAX_DEPTH) {
                let ending = if rejected {
                    Ending::Unexpected { position }
                } else {
                    Ending::TooDeep { position }
                };
                return matches.finish_automaton(kept, ending);
            }
            positions[kept] = position;
            lanes[kept] = lane;
            kept += effect.verdict as usize;
        }
        let state = self.skip(row, len - next) / self.width / self.tops;
        matches.finish_automaton(kept, Ending::Finished { state, depth });
    }

    /// The row after `count` bytes that are no target.
    fn skip(&self, mut row: usize, mut count: usize) -> usize {
        while count > 0 {
            let to = self.entries[0].rows[row] as usize;
            if to == row {
                break;
            }
            row = to;
            count -= 1;
        }
        row
    }
}
