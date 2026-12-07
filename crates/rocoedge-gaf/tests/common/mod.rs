//! 差分测试共用的夹具定位与 JSON 比对。
//!
//! 每个集成测试二进制都会各自编译一份这个模块，各自只用得到其中一部分，
//! 所以这里关掉 dead_code，而不是按测试文件去裁剪辅助函数。
#![allow(dead_code)]

use std::collections::BTreeMap;
use std::fs;
use std::future::Future;
use std::io::Read;
use std::path::PathBuf;
use std::pin::Pin;
use std::task::{Context, Poll, Waker};

use serde_json::{Map, Value};

// ── future 轮询 ───────────────────────────────────────────────────────────
//
// 集成测试里没有执行器，而 `AnimationOperation` 的句柄就是普通 future。用
// `Waker::noop()` 推进一步就够了：被测代码从不要求自己被真正调度过，只要求
// 有人来问它"好了没"。

/// 推进一步。
pub fn poll_once<F: Future>(future: Pin<&mut F>) -> Poll<F::Output> {
  let mut context = Context::from_waker(Waker::noop());
  future.poll(&mut context)
}

/// 已经定下就取值，否则 `None`。**取走的值不会再回来**，只能用一次。
pub fn poll_value<T>(future: Pin<&mut impl Future<Output = T>>) -> Option<T> {
  match poll_once(future) {
    Poll::Ready(value) => Some(value),
    Poll::Pending => None,
  }
}

/// 还没定下来。
pub fn poll_pending<T>(future: Pin<&mut impl Future<Output = T>>) -> bool {
  poll_once(future).is_pending()
}

/// Locate optional external corpus fixtures via `ROCOEDGE_GAF_FIXTURES_DIR`.
pub fn fixture(relative: &str) -> PathBuf {
  let root = std::env::var_os("ROCOEDGE_GAF_FIXTURES_DIR")
    .map(PathBuf::from)
    .unwrap_or_else(|| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures"));
  root.join(relative)
}

/// 读字节。
pub fn read_bytes(relative: &str) -> Vec<u8> {
  let path = fixture(relative);
  fs::read(&path).unwrap_or_else(|error| panic!("read {}: {error}", path.display()))
}

/// 读文本。
pub fn read_text(relative: &str) -> String {
  let path = fixture(relative);
  fs::read_to_string(&path).unwrap_or_else(|error| panic!("read {}: {error}", path.display()))
}

/// 读 JSON。
pub fn read_json(relative: &str) -> Value {
  let path = fixture(relative);
  let text =
    fs::read_to_string(&path).unwrap_or_else(|error| panic!("read {}: {error}", path.display()));
  serde_json::from_str(&text).unwrap_or_else(|error| panic!("parse {}: {error}", path.display()))
}

/// 读 gzip 压缩的 JSON。
pub fn read_gzip_json(relative: &str) -> Value {
  let bytes = read_bytes(relative);
  let mut decoder = flate2::read::GzDecoder::new(bytes.as_slice());
  let mut text = String::new();
  decoder.read_to_string(&mut text).expect("gunzip fixture");
  serde_json::from_str(&text).expect("parse gunzipped fixture")
}

/// 规范化 JSON，供跨生产者比对。
///
/// 这份逻辑照抄 C# 侧的 `Canonical`：官方 JS 加载器与二进制解码器对字段缺席
/// 的表示不同（前者省略键，后者写 `null`），还有三处历史包袱要抹平——
/// `maskObjectIdRef` 可能被包一层、三个 `has*` 标志可能是 `0`/`false`/`true`、
/// 以及几个纯派生字段要丢掉。**比原始 JSON 是没意义的**，必须先过这里。
pub fn canonical(node: &Value) -> Value {
  match node {
    Value::Array(items) => Value::Array(items.iter().map(canonical).collect()),
    Value::Object(map) => {
      let mut keys: Vec<&String> = map.keys().collect();
      keys.sort();
      let mut out = Map::new();
      for key in keys {
        let Some(value) = map.get(key) else {
          continue;
        };
        if value.is_null() || is_derived_key(key) {
          continue;
        }
        let entry = match key.as_str() {
          // 官方 JSON 把遮罩引用包了一层，这里摊平。
          "maskObjectIdRef" if value.is_object() => {
            value.get("maskObjectIdRef").cloned().unwrap_or(Value::Null)
          }
          // 标志位归一成布尔：只有字面 `0` 与 `false` 算假。
          "hasColorTransform" | "hasMask" | "hasEffect" => {
            Value::Bool(!matches!(value.to_string().as_str(), "0" | "false"))
          }
          _ => canonical(value),
        };
        out.insert(key.clone(), entry);
      }
      Value::Object(out)
    }
    other => other.clone(),
  }
}

/// 规范化时丢弃的键。
fn is_derived_key(key: &str) -> bool {
  matches!(key, "tagName" | "hasChangesInDisplayList" | "hasActions")
}

/// 递归比对，数字带相对容差。
///
/// 两侧的浮点来自不同的序列化器（JS 与 Rust 的最短往返表示不同），
/// 所以数字不能按位比。容差与 C# 侧一致。
pub fn compare_json(expected: &Value, actual: &Value, path: &str) -> Result<(), String> {
  match (expected, actual) {
    (Value::Object(want), Value::Object(got)) => {
      if want.len() != got.len() {
        let keys = |map: &Map<String, Value>| map.keys().cloned().collect::<Vec<_>>().join(",");
        return Err(format!(
          "{path} object keys [{}] vs [{}]",
          keys(want),
          keys(got)
        ));
      }
      for (key, value) in want {
        let Some(other) = got.get(key) else {
          return Err(format!("{path} missing {key}"));
        };
        compare_json(value, other, &format!("{path}.{key}"))?;
      }
      Ok(())
    }
    (Value::Array(want), Value::Array(got)) => {
      if want.len() != got.len() {
        return Err(format!(
          "{path} array length {} vs {}",
          want.len(),
          got.len()
        ));
      }
      for (index, (value, other)) in want.iter().zip(got).enumerate() {
        compare_json(value, other, &format!("{path}[{index}]"))?;
      }
      Ok(())
    }
    (Value::Number(want), Value::Number(got)) => {
      let x = want.as_f64().unwrap_or(f64::NAN);
      let y = got.as_f64().unwrap_or(f64::NAN);
      if (x - y).abs() <= 1.0_f64.max(y.abs()) * 1e-6 {
        Ok(())
      } else {
        Err(format!("{path} number {x} vs {y}"))
      }
    }
    _ => {
      if expected == actual {
        Ok(())
      } else {
        Err(format!("{path} value {expected} vs {actual}"))
      }
    }
  }
}

/// 把 `gaf-compatibility.json.gz` 的 `sources[]` 按索引取出来备用。
pub fn source_models(fixture_root: &Value) -> BTreeMap<i64, Value> {
  let mut models = BTreeMap::new();
  if let Some(sources) = fixture_root.get("sources").and_then(Value::as_array) {
    for (index, source) in sources.iter().enumerate() {
      models.insert(index as i64, source.clone());
    }
  }
  models
}
