//! Targets: what an engine looks for, and the rules a configuration must obey.

use crate::error::BuildError;

/// Most targets one engine accepts. A stored identity is one non-zero byte.
pub(crate) const MAX_TARGETS: usize = 255;

/// The identity of a target: its position in the configuration.
///
/// The first target declared on the builder is `0`, the next is `1`, and so on,
/// on every CPU. You can therefore match on [`index`](Self::index) directly:
///
/// ```
/// # fn main() -> Result<(), findchars::BuildError> {
/// const COMMA: usize = 0;
/// const NEWLINE: usize = 1;
///
/// let engine = findchars::Engine::builder()
///     .bytes("comma", b",")
///     .bytes("newline", b"\n")
///     .build()?;
///
/// let mut matches = findchars::Matches::new();
/// let (mut fields, mut rows) = (0, 0);
/// for m in engine.find(b"a,b\nc,d\n", &mut matches) {
///     match m.target.index() {
///         COMMA => fields += 1,
///         NEWLINE => rows += 1,
///         _ => unreachable!(),
///     }
/// }
/// assert_eq!((fields, rows), (2, 2));
/// # Ok(())
/// # }
/// ```
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct TargetId(u8);

impl TargetId {
    /// The target declared at `index` on the builder, counting from zero.
    ///
    /// # Panics
    /// Panics if `index` is 255 or more, which no engine accepts.
    pub const fn new(index: usize) -> Self {
        assert!(index < MAX_TARGETS, "an engine has at most 255 targets");
        Self(index as u8)
    }

    /// Position in the configuration, counting from zero.
    #[inline]
    pub const fn index(self) -> usize {
        self.0 as usize
    }

    /// The byte that represents this target in a result lane: `index + 1`.
    /// Only [chunk filters](crate::ChunkFilter) need this.
    #[inline]
    pub const fn lane(self) -> u8 {
        self.0 + 1
    }

    /// The target a result lane holds, or `None` for an empty lane.
    #[inline]
    pub const fn from_lane(lane: u8) -> Option<Self> {
        match lane {
            0 => None,
            v => Some(Self(v - 1)),
        }
    }
}

#[derive(Debug, Clone)]
pub(crate) enum Kind {
    /// ASCII bytes sharing one identity, sorted and without duplicates.
    Bytes(Vec<u8>),
    Char(char),
    /// Inclusive, unsigned.
    Range(u8, u8),
}

#[derive(Debug, Clone)]
pub(crate) struct Target {
    pub name: String,
    pub kind: Kind,
}

impl Target {
    /// The single bytes this target matches; empty for a multi-byte character.
    fn single_bytes(&self) -> Vec<u8> {
        match &self.kind {
            Kind::Bytes(bytes) => bytes.clone(),
            Kind::Char(c) if c.is_ascii() => vec![*c as u8],
            Kind::Char(_) => Vec::new(),
            Kind::Range(from, to) => (*from..=*to).collect(),
        }
    }
}

/// Checks a whole configuration ([ENGINE-002], [ENGINE-012], [ENGINE-016]).
pub(crate) fn validate(targets: &[Target]) -> Result<(), BuildError> {
    if targets.is_empty() {
        return Err(BuildError::NoTargets);
    }
    if targets.len() > MAX_TARGETS {
        return Err(BuildError::TooManyTargets {
            count: targets.len(),
        });
    }

    let mut names = std::collections::HashSet::new();
    let mut owner: [Option<&str>; 256] = [None; 256];
    for target in targets {
        if !names.insert(target.name.as_str()) {
            return Err(BuildError::DuplicateName {
                name: target.name.clone(),
            });
        }
        match &target.kind {
            Kind::Bytes(bytes) => {
                if bytes.is_empty() {
                    return Err(BuildError::EmptyTarget {
                        name: target.name.clone(),
                    });
                }
                if let Some(&byte) = bytes.iter().find(|b| !b.is_ascii()) {
                    return Err(BuildError::NonAsciiByte {
                        name: target.name.clone(),
                        byte,
                    });
                }
            }
            Kind::Range(from, to) if from > to => {
                return Err(BuildError::EmptyTarget {
                    name: target.name.clone(),
                });
            }
            _ => {}
        }
        for byte in target.single_bytes() {
            if let Some(first) = owner[byte as usize].replace(&target.name) {
                return Err(BuildError::Overlap {
                    first: first.to_string(),
                    second: target.name.clone(),
                    shared: format!("byte 0x{byte:02X}"),
                });
            }
        }
    }

    // Multi-byte characters: distinct from each other, and their first byte
    // not claimed by a range.
    let mut chars = std::collections::HashMap::new();
    for target in targets {
        let Kind::Char(c) = target.kind else { continue };
        if c.is_ascii() {
            continue;
        }
        let shared = if let Some(first) = chars.insert(c, target.name.as_str()) {
            Some((first, format!("character {c:?}")))
        } else {
            let lead = c.encode_utf8(&mut [0; 4]).as_bytes()[0];
            owner[lead as usize]
                .map(|first| (first, format!("byte 0x{lead:02X}, the start of {c:?}")))
        };
        if let Some((first, shared)) = shared {
            return Err(BuildError::Overlap {
                first: first.to_string(),
                second: target.name.clone(),
                shared,
            });
        }
    }
    Ok(())
}
