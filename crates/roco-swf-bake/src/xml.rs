//! FFDec XML is an external serialization boundary. Its temporary tree does not
//! escape the source adapter. Entity references are preserved, never dropped.
use crate::BakePhase as Phase;
use crate::{error, BakeContext, Result};
use quick_xml::{
  events::{BytesStart, Event},
  Reader,
};
use std::collections::BTreeMap;

#[derive(Debug, Clone)]
pub(crate) struct Node {
  pub name: String,
  pub attrs: BTreeMap<String, String>,
  pub text: String,
  pub children: Vec<Node>,
}
impl Node {
  pub fn attr(&self, key: &str) -> Result<&str> {
    self
      .attrs
      .get(key)
      .map(String::as_str)
      .ok_or_else(|| error(Phase::Xml, &self.name, format!("missing attribute {key}")))
  }
  pub fn number<T: std::str::FromStr>(&self, key: &str) -> Result<T> {
    let value = self.attr(key)?;
    value
      .parse()
      .map_err(|_| error(Phase::Xml, &self.name, format!("invalid {key}={value:?}")))
  }
  pub fn flag(&self, key: &str) -> Result<bool> {
    match self.attrs.get(key).map(String::as_str) {
      Some("true") => Ok(true),
      Some("false") | None => Ok(false),
      Some(value) => Err(error(
        Phase::Xml,
        &self.name,
        format!("invalid {key}={value:?}"),
      )),
    }
  }
  pub fn child(&self, name: &str) -> Result<&Node> {
    self
      .children
      .iter()
      .find(|n| n.name == name)
      .ok_or_else(|| error(Phase::Xml, &self.name, format!("missing child {name}")))
  }
  pub fn kind(&self) -> Result<&str> {
    self.attr("type")
  }
}
fn start(value: &BytesStart<'_>, reader: &Reader<&[u8]>) -> Result<Node> {
  let name = std::str::from_utf8(value.name().as_ref())
    .map_err(|e| error(Phase::Xml, "tag", e))?
    .to_owned();
  let mut attrs = BTreeMap::new();
  for attr in value.attributes() {
    let attr = attr.map_err(|e| error(Phase::Xml, &name, e))?;
    let key = std::str::from_utf8(attr.key.as_ref())
      .map_err(|e| error(Phase::Xml, &name, e))?
      .to_owned();
    let text = attr
      .decoded_and_normalized_value(quick_xml::XmlVersion::Implicit1_0, reader.decoder())
      .map_err(|e| error(Phase::Xml, &name, e))?
      .into_owned();
    if attrs.insert(key.clone(), text).is_some() {
      return Err(error(
        Phase::Xml,
        &name,
        format!("duplicate attribute {key}"),
      ));
    }
  }
  Ok(Node {
    name,
    attrs,
    text: String::new(),
    children: Vec::new(),
  })
}
pub(crate) fn parse(text: &str, max_bytes: usize, context: &BakeContext<'_>) -> Result<Node> {
  if text.len() > max_bytes {
    return Err(error(
      Phase::Xml,
      "source",
      format!("XML exceeds {max_bytes} bytes"),
    ));
  }
  // The node budget scales with the accepted byte budget: a source that is
  // allowed to be larger may legitimately contain more elements, while an
  // input-sized bound still stops an adversarially deep or wide document.
  // 3103-class effects carry roughly one element per 100 bytes.
  let node_limit = (max_bytes / 96).max(250_000);
  let mut reader = Reader::from_str(text);
  let mut stack = vec![Node {
    name: "document".into(),
    attrs: BTreeMap::new(),
    text: String::new(),
    children: Vec::new(),
  }];
  let mut count = 0usize;
  loop {
    context.check()?;
    match reader
      .read_event()
      .map_err(|e| error(Phase::Xml, reader.buffer_position(), e))?
    {
      Event::Start(value) => {
        count += 1;
        if stack.len() > 96 {
          return Err(error(Phase::Xml, "source", "depth budget exceeded"));
        }
        if count > node_limit {
          return Err(error(Phase::Xml, "source", "node budget exceeded"));
        }
        stack.push(start(&value, &reader)?);
      }
      Event::Empty(value) => {
        count += 1;
        if count > node_limit {
          return Err(error(Phase::Xml, "source", "node budget exceeded"));
        }
        let node = start(&value, &reader)?;
        stack
          .last_mut()
          .ok_or_else(|| error(Phase::Xml, "source", "missing parent"))?
          .children
          .push(node);
      }
      Event::End(_) => {
        let node = stack
          .pop()
          .ok_or_else(|| error(Phase::Xml, "source", "unexpected end"))?;
        stack
          .last_mut()
          .ok_or_else(|| error(Phase::Xml, "source", "unexpected root end"))?
          .children
          .push(node);
      }
      Event::Text(value) => {
        let text = value.decode().map_err(|e| error(Phase::Xml, "text", e))?;
        stack
          .last_mut()
          .ok_or_else(|| error(Phase::Xml, "source", "text outside root"))?
          .text
          .push_str(&text);
      }
      Event::GeneralRef(value) => {
        let reference = value.decode().map_err(|e| error(Phase::Xml, "entity", e))?;
        let escaped = format!("&{reference};");
        let decoded =
          quick_xml::escape::unescape(&escaped).map_err(|e| error(Phase::Xml, "entity", e))?;
        stack
          .last_mut()
          .ok_or_else(|| error(Phase::Xml, "source", "entity outside root"))?
          .text
          .push_str(&decoded);
      }
      Event::CData(value) => {
        let text = value.decode().map_err(|e| error(Phase::Xml, "CDATA", e))?;
        stack
          .last_mut()
          .ok_or_else(|| error(Phase::Xml, "source", "CDATA outside root"))?
          .text
          .push_str(&text);
      }
      Event::DocType(_) | Event::PI(_) => {
        return Err(error(
          Phase::Xml,
          "source",
          "DTD/processing instructions unsupported",
        ))
      }
      Event::Decl(_) | Event::Comment(_) => (),
      Event::Eof => break,
    }
  }
  if stack.len() != 1 {
    return Err(error(Phase::Xml, "source", "unclosed elements"));
  }
  let document = stack
    .pop()
    .ok_or_else(|| error(Phase::Xml, "source", "empty XML"))?;
  if document.children.len() != 1 || !document.text.trim().is_empty() {
    return Err(error(Phase::Xml, "source", "expected one root"));
  }
  document
    .children
    .into_iter()
    .next()
    .ok_or_else(|| error(Phase::Xml, "source", "missing root"))
}
