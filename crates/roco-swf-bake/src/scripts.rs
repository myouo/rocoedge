//! A deliberately closed ActionScript frame-script compiler. Every constructor
//! and method is checked; an unknown statement is an error, never silently lost.
use crate::BakePhase as Phase;
use crate::{error, Result};
use std::collections::{BTreeMap, BTreeSet};

#[derive(Debug, Clone, PartialEq)]
pub(crate) enum Action {
  Stop,
  Play,
  GotoStop(String),
  GotoPlay(String),
  Dispatch {
    name: String,
    bubbles: bool,
    cancelable: bool,
  },
}
#[derive(Debug, Clone, PartialEq)]
enum Token {
  Id(String),
  String(String),
  Number(u32),
  Mark(char),
}
fn id(token: Option<&Token>, value: &str) -> bool {
  matches!(token, Some(Token::Id(s)) if s == value)
}
fn mark(token: Option<&Token>, value: char) -> bool {
  token == Some(&Token::Mark(value))
}

fn tokens(source: &str, resource: &str) -> Result<Vec<Token>> {
  if source.len() > 1024 * 1024 {
    return Err(error(Phase::Script, resource, "script exceeds 1 MiB"));
  }
  let mut chars = source.chars().peekable();
  let mut result = Vec::new();
  while let Some(c) = chars.next() {
    if c.is_whitespace() {
      continue;
    }
    if c == '/' && chars.peek() == Some(&'/') {
      for ch in chars.by_ref() {
        if ch == '\n' {
          break;
        }
      }
    } else if c == '/' && chars.peek() == Some(&'*') {
      chars.next();
      let mut closed = false;
      let mut previous = ' ';
      for ch in chars.by_ref() {
        if previous == '*' && ch == '/' {
          closed = true;
          break;
        }
        previous = ch;
      }
      if !closed {
        return Err(error(Phase::Script, resource, "unclosed comment"));
      }
    } else if c == '§' {
      // FFDec quotes non-AS3 identifiers (including old numeric FLA names).
      let mut name = String::new();
      let mut closed = false;
      for ch in chars.by_ref() {
        if ch == '§' {
          closed = true;
          break;
        }
        name.push(ch);
      }
      if !closed || name.is_empty() {
        return Err(error(
          Phase::Script,
          resource,
          "invalid FFDec quoted identifier",
        ));
      }
      result.push(Token::Id(name));
    } else if c == '"' || c == '\'' {
      let mut text = String::new();
      let mut closed = false;
      while let Some(ch) = chars.next() {
        if ch == c {
          closed = true;
          break;
        }
        if ch == '\\' {
          let escaped = chars
            .next()
            .ok_or_else(|| error(Phase::Script, resource, "truncated escape"))?;
          match escaped {
            'n' => text.push('\n'),
            'r' => text.push('\r'),
            't' => text.push('\t'),
            '\\' | '\'' | '"' => text.push(escaped),
            'u' | 'x' => {
              let length = if escaped == 'u' { 4 } else { 2 };
              let hex: String = chars.by_ref().take(length).collect();
              if hex.len() != length {
                return Err(error(Phase::Script, resource, "truncated numeric escape"));
              }
              let number = u32::from_str_radix(&hex, 16).map_err(|e| {
                error(
                  Phase::Script,
                  resource,
                  format!("invalid escape {hex:?}: {e}"),
                )
              })?;
              let value = char::from_u32(number).ok_or_else(|| {
                error(
                  Phase::Script,
                  resource,
                  format!("invalid code point {number}"),
                )
              })?;
              text.push(value);
            }
            _ => {
              return Err(error(
                Phase::Script,
                resource,
                format!("unsupported string escape {escaped:?}"),
              ))
            }
          }
        } else {
          text.push(ch);
        }
      }
      if !closed {
        return Err(error(Phase::Script, resource, "unclosed string"));
      }
      result.push(Token::String(text));
    } else if c.is_ascii_digit() {
      let mut number = c.to_string();
      while chars.peek().is_some_and(char::is_ascii_digit) {
        if let Some(ch) = chars.next() {
          number.push(ch);
        }
      }
      result.push(Token::Number(number.parse().map_err(|_| {
        error(Phase::Script, resource, format!("invalid number {number}"))
      })?));
    } else if c.is_alphabetic() || c == '_' || c == '$' {
      let mut name = c.to_string();
      while chars
        .peek()
        .is_some_and(|ch| ch.is_alphanumeric() || *ch == '_' || *ch == '$')
      {
        if let Some(ch) = chars.next() {
          name.push(ch);
        }
      }
      result.push(Token::Id(name));
    } else {
      result.push(Token::Mark(c));
    }
    if result.len() > 100_000 {
      return Err(error(Phase::Script, resource, "token budget exceeded"));
    }
  }
  Ok(result)
}

struct Calls<'a> {
  source: &'a [Token],
  offset: usize,
  resource: &'a str,
}
impl<'a> Calls<'a> {
  fn take(&mut self) -> Result<&'a Token> {
    let value = self
      .source
      .get(self.offset)
      .ok_or_else(|| error(Phase::Script, self.resource, "unexpected end of statement"))?;
    self.offset += 1;
    Ok(value)
  }
  fn expected(&mut self, expected: Token) -> Result<()> {
    let actual = self.take()?;
    if *actual != expected {
      return Err(error(
        Phase::Script,
        self.resource,
        format!("expected {expected:?}, found {actual:?}"),
      ));
    }
    Ok(())
  }
  fn next(&mut self) -> Result<Option<(String, &'a [Token])>> {
    while mark(self.source.get(self.offset), ';') {
      self.offset += 1;
    }
    if self.offset == self.source.len() {
      return Ok(None);
    }
    if id(self.source.get(self.offset), "this") {
      self.offset += 1;
      self.expected(Token::Mark('.'))?;
    }
    let Token::Id(name) = self.take()? else {
      return Err(error(
        Phase::Script,
        self.resource,
        "expected a frame instruction",
      ));
    };
    let name = name.clone();
    self.expected(Token::Mark('('))?;
    let start = self.offset;
    let mut depth = 1;
    while depth > 0 {
      match self.take()? {
        Token::Mark('(') => depth += 1,
        Token::Mark(')') => depth -= 1,
        _ => (),
      }
    }
    let args = self
      .source
      .get(start..self.offset.saturating_sub(1))
      .ok_or_else(|| error(Phase::Script, self.resource, "invalid call range"))?;
    self.expected(Token::Mark(';'))?;
    Ok(Some((name, args)))
  }
}

fn frame_actions(body: &[Token], resource: &str) -> Result<Vec<Action>> {
  let mut calls = Calls {
    source: body,
    offset: 0,
    resource,
  };
  let mut actions = Vec::new();
  while let Some((name, args)) = calls.next()? {
    let action = match (name.as_str(), args) {
      ("stop", []) => Action::Stop,
      ("play", []) => Action::Play,
      ("gotoAndStop" | "gotoAndPlay", [Token::Number(frame)]) if *frame > 0 => {
        if name == "gotoAndPlay" {
          Action::GotoPlay(frame.to_string())
        } else {
          Action::GotoStop(frame.to_string())
        }
      }
      ("gotoAndStop" | "gotoAndPlay", [Token::String(label)]) if !label.is_empty() => {
        if name == "gotoAndPlay" {
          Action::GotoPlay(label.clone())
        } else {
          Action::GotoStop(label.clone())
        }
      }
      ("dispatchEvent", args) => {
        let mut args = Calls {
          source: args,
          offset: 0,
          resource,
        };
        args.expected(Token::Id("new".into()))?;
        args.expected(Token::Id("Event".into()))?;
        args.expected(Token::Mark('('))?;
        let Token::String(event) = args.take()? else {
          return Err(error(
            Phase::Script,
            resource,
            "event name must be a string literal",
          ));
        };
        let name = event.clone();
        let mut flags = Vec::new();
        while mark(args.source.get(args.offset), ',') {
          args.offset += 1;
          flags.push(match args.take()? {
            Token::Id(flag) if flag == "true" => true,
            Token::Id(flag) if flag == "false" => false,
            token => {
              return Err(error(
                Phase::Script,
                resource,
                format!("event flag must be literal: {token:?}"),
              ))
            }
          });
        }
        args.expected(Token::Mark(')'))?;
        if args.offset != args.source.len() || flags.len() > 2 || name.is_empty() {
          return Err(error(
            Phase::Script,
            resource,
            "unsupported Event constructor",
          ));
        }
        Action::Dispatch {
          name,
          bubbles: flags.first().copied().unwrap_or(false),
          cancelable: flags.get(1).copied().unwrap_or(false),
        }
      }
      _ => {
        return Err(error(
          Phase::Script,
          resource,
          format!("unsupported frame instruction {name}({args:?})"),
        ))
      }
    };
    actions.push(action);
  }
  Ok(actions)
}

pub(crate) fn compile(
  source: &str,
  resource: &str,
  frame_count: u32,
) -> Result<BTreeMap<u32, Vec<Action>>> {
  let values = tokens(source, resource)?;
  let mut cursor = 0;
  let mut methods = BTreeMap::new();
  let mut registrations = BTreeMap::new();
  let class_name = resource
    .rsplit('.')
    .next()
    .ok_or_else(|| error(Phase::Script, resource, "missing class name"))?;
  let declared = values
    .windows(2)
    .filter(|pair| id(pair.first(), "class"))
    .map(|pair| pair.get(1))
    .collect::<Vec<_>>();
  if declared.len() != 1
    || !matches!(declared.first(),Some(Some(Token::Id(name))) if name == class_name)
  {
    return Err(error(
      Phase::Script,
      resource,
      "exported class declaration differs from SymbolClass",
    ));
  }
  let class_index = values
    .iter()
    .position(|token| id(Some(token), "class"))
    .ok_or_else(|| error(Phase::Script, resource, "missing class"))?;
  if !id(values.get(class_index + 2), "extends") || !id(values.get(class_index + 3), "MovieClip") {
    return Err(error(
      Phase::Script,
      resource,
      "only direct MovieClip timeline classes are compiled",
    ));
  }
  let mut constructor_seen = false;
  while cursor < values.len() {
    if mark(values.get(cursor), '[') {
      cursor += 1;
      while !mark(values.get(cursor), ']') {
        if cursor >= values.len() {
          return Err(error(Phase::Script, resource, "unclosed metadata"));
        }
        cursor += 1;
      }
    } else if id(values.get(cursor), "function") {
      cursor += 1;
      let Some(Token::Id(name)) = values.get(cursor) else {
        return Err(error(Phase::Script, resource, "invalid method name"));
      };
      let name = name.clone();
      cursor += 1;
      while !mark(values.get(cursor), '{') {
        if cursor >= values.len() {
          return Err(error(Phase::Script, resource, "method has no body"));
        }
        cursor += 1;
      }
      cursor += 1;
      let start = cursor;
      let mut depth = 1;
      while depth > 0 {
        match values.get(cursor) {
          Some(Token::Mark('{')) => depth += 1,
          Some(Token::Mark('}')) => depth -= 1,
          None => return Err(error(Phase::Script, resource, "unclosed method")),
          _ => (),
        }
        cursor += 1;
      }
      let body = values
        .get(start..cursor.saturating_sub(1))
        .ok_or_else(|| error(Phase::Script, resource, "invalid method range"))?;
      if name == class_name {
        if constructor_seen {
          return Err(error(Phase::Script, resource, "duplicate constructor"));
        }
        constructor_seen = true;
        let mut calls = Calls {
          source: body,
          offset: 0,
          resource,
        };
        while let Some((call, args)) = calls.next()? {
          if call == "super" && args.is_empty() {
            continue;
          }
          if call != "addFrameScript" {
            return Err(error(
              Phase::Script,
              resource,
              format!("unsupported constructor call {call}"),
            ));
          }
          let mut args_cursor = 0;
          while args_cursor < args.len() {
            let Some(Token::Number(frame)) = args.get(args_cursor) else {
              return Err(error(
                Phase::Script,
                resource,
                "frame registration must use an integer",
              ));
            };
            let frame = frame
              .checked_add(1)
              .filter(|frame| *frame <= frame_count)
              .ok_or_else(|| error(Phase::Script, resource, "registered frame outside timeline"))?;
            args_cursor += 1;
            if !mark(args.get(args_cursor), ',') {
              return Err(error(
                Phase::Script,
                resource,
                "missing registration separator",
              ));
            }
            args_cursor += 1;
            if id(args.get(args_cursor), "this") {
              args_cursor += 1;
              if !mark(args.get(args_cursor), '.') {
                return Err(error(Phase::Script, resource, "invalid callback scope"));
              }
              args_cursor += 1;
            }
            let Some(Token::Id(method)) = args.get(args_cursor) else {
              return Err(error(
                Phase::Script,
                resource,
                "frame callback must be a method",
              ));
            };
            if registrations.insert(frame, method.clone()).is_some() {
              return Err(error(
                Phase::Script,
                resource,
                format!("duplicate frame registration {frame}"),
              ));
            }
            args_cursor += 1;
            if args_cursor < args.len() {
              if !mark(args.get(args_cursor), ',') {
                return Err(error(Phase::Script, resource, "invalid frame registration"));
              }
              args_cursor += 1;
            }
          }
        }
      } else if methods
        .insert(name.clone(), frame_actions(body, resource)?)
        .is_some()
      {
        return Err(error(
          Phase::Script,
          resource,
          format!("duplicate method {name}"),
        ));
      }
      continue;
    } else if mark(values.get(cursor), '(') {
      return Err(error(
        Phase::Script,
        resource,
        "package/class initialization requires runtime execution",
      ));
    } else if mark(values.get(cursor), '=') {
      return Err(error(
        Phase::Script,
        resource,
        "class field initializer requires runtime execution",
      ));
    }
    cursor += 1;
  }
  let used: BTreeSet<_> = registrations.values().cloned().collect();
  if !constructor_seen {
    return Err(error(
      Phase::Script,
      resource,
      "missing exported constructor",
    ));
  }
  if methods.keys().any(|name| !used.contains(name)) {
    return Err(error(
      Phase::Script,
      resource,
      "unregistered method requires runtime execution",
    ));
  }
  registrations
    .into_iter()
    .map(|(frame, name)| {
      methods
        .get(&name)
        .cloned()
        .map(|actions| (frame, actions))
        .ok_or_else(|| error(Phase::Script, resource, format!("missing callback {name}")))
    })
    .collect()
}
