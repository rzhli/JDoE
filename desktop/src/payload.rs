//! Owned application values. These are converted directly to Julia objects by jlrs.
//! No text format or serialization library participates in the engine interface.
use std::{
    collections::{BTreeMap, HashMap, HashSet},
    fmt,
    ops::{Index, IndexMut},
    path::{Path, PathBuf},
};

#[derive(Clone, Debug, Default)]
pub enum Value {
    #[default]
    Null,
    Bool(bool),
    Int(i64),
    UInt(u64),
    Float(f64),
    String(String),
    Array(Vec<Value>),
    Object(BTreeMap<String, Value>),
}
impl Value {
    pub fn as_str(&self) -> Option<&str> {
        if let Self::String(v) = self {
            Some(v)
        } else {
            None
        }
    }
    pub fn as_bool(&self) -> Option<bool> {
        if let Self::Bool(v) = self {
            Some(*v)
        } else {
            None
        }
    }
    pub fn as_i64(&self) -> Option<i64> {
        match self {
            Self::Int(v) => Some(*v),
            Self::UInt(v) => (*v).try_into().ok(),
            _ => None,
        }
    }
    pub fn as_u64(&self) -> Option<u64> {
        match self {
            Self::UInt(v) => Some(*v),
            Self::Int(v) => (*v).try_into().ok(),
            _ => None,
        }
    }
    pub fn as_f64(&self) -> Option<f64> {
        match self {
            Self::Float(v) => Some(*v),
            Self::Int(v) => Some(*v as f64),
            Self::UInt(v) => Some(*v as f64),
            _ => None,
        }
    }
    pub fn as_array(&self) -> Option<&Vec<Value>> {
        if let Self::Array(v) = self {
            Some(v)
        } else {
            None
        }
    }
    pub fn is_null(&self) -> bool {
        matches!(self, Self::Null)
    }
    pub fn is_array(&self) -> bool {
        matches!(self, Self::Array(_))
    }
    pub fn is_number(&self) -> bool {
        matches!(self, Self::Int(_) | Self::UInt(_) | Self::Float(_))
    }
    pub fn get(&self, key: &str) -> Option<&Value> {
        if let Self::Object(v) = self {
            v.get(key)
        } else {
            None
        }
    }
}
impl Index<&str> for Value {
    type Output = Value;
    fn index(&self, key: &str) -> &Value {
        self.get(key).unwrap_or(&Value::Null)
    }
}
impl Index<&String> for Value {
    type Output = Value;
    fn index(&self, key: &String) -> &Value {
        &self[key.as_str()]
    }
}
impl Index<usize> for Value {
    type Output = Value;
    fn index(&self, key: usize) -> &Value {
        self.as_array()
            .and_then(|v| v.get(key))
            .unwrap_or(&Value::Null)
    }
}
impl IndexMut<&str> for Value {
    fn index_mut(&mut self, key: &str) -> &mut Value {
        if self.is_null() {
            *self = Self::Object(BTreeMap::new());
        }
        match self {
            Self::Object(v) => v.entry(key.into()).or_default(),
            _ => panic!("Expected a record"),
        }
    }
}
impl PartialEq for Value {
    fn eq(&self, other: &Self) -> bool {
        match (self, other) {
            (Self::Null, Self::Null) => true,
            (Self::Bool(a), Self::Bool(b)) => a == b,
            (Self::Int(a), Self::Int(b)) => a == b,
            (Self::UInt(a), Self::UInt(b)) => a == b,
            (Self::Int(a), Self::UInt(b)) | (Self::UInt(b), Self::Int(a)) => {
                *a >= 0 && *a as u64 == *b
            }
            (Self::Float(a), Self::Float(b)) => a == b,
            (Self::String(a), Self::String(b)) => a == b,
            (Self::Array(a), Self::Array(b)) => a == b,
            (Self::Object(a), Self::Object(b)) => a == b,
            _ => false,
        }
    }
}
impl fmt::Display for Value {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Null => Ok(()),
            Self::Bool(v) => v.fmt(f),
            Self::Int(v) => v.fmt(f),
            Self::UInt(v) => v.fmt(f),
            Self::Float(v) => v.fmt(f),
            Self::String(v) => f.write_str(v),
            _ => write!(f, "{self:?}"),
        }
    }
}

pub trait ToValue {
    fn to_value(&self) -> Value;
}
impl<T: ToValue + ?Sized> ToValue for &T {
    fn to_value(&self) -> Value {
        (**self).to_value()
    }
}
impl ToValue for Value {
    fn to_value(&self) -> Value {
        self.clone()
    }
}
impl ToValue for str {
    fn to_value(&self) -> Value {
        Value::String(self.into())
    }
}
impl ToValue for String {
    fn to_value(&self) -> Value {
        Value::String(self.clone())
    }
}
impl ToValue for bool {
    fn to_value(&self) -> Value {
        Value::Bool(*self)
    }
}
impl ToValue for () {
    fn to_value(&self) -> Value {
        Value::Null
    }
}
impl ToValue for Path {
    fn to_value(&self) -> Value {
        self.to_string_lossy().as_ref().to_value()
    }
}
impl ToValue for PathBuf {
    fn to_value(&self) -> Value {
        self.as_path().to_value()
    }
}
impl<T: ToValue> ToValue for Option<T> {
    fn to_value(&self) -> Value {
        self.as_ref().map_or(Value::Null, ToValue::to_value)
    }
}
impl<T: ToValue> ToValue for [T] {
    fn to_value(&self) -> Value {
        Value::Array(self.iter().map(ToValue::to_value).collect())
    }
}
impl<T: ToValue, const N: usize> ToValue for [T; N] {
    fn to_value(&self) -> Value {
        self.as_slice().to_value()
    }
}
impl<T: ToValue> ToValue for Vec<T> {
    fn to_value(&self) -> Value {
        self.as_slice().to_value()
    }
}
impl<T: ToValue> ToValue for HashSet<T> {
    fn to_value(&self) -> Value {
        Value::Array(self.iter().map(ToValue::to_value).collect())
    }
}
impl<T: ToValue> ToValue for HashMap<String, T> {
    fn to_value(&self) -> Value {
        Value::Object(
            self.iter()
                .map(|(k, v)| (k.clone(), v.to_value()))
                .collect(),
        )
    }
}
impl<T: ToValue> ToValue for BTreeMap<String, T> {
    fn to_value(&self) -> Value {
        Value::Object(
            self.iter()
                .map(|(k, v)| (k.clone(), v.to_value()))
                .collect(),
        )
    }
}
macro_rules! numbers {
    ($variant:ident: $($t:ty),*) => {$(
        impl ToValue for $t {
            fn to_value(&self) -> Value {
                Value::$variant(*self as _)
            }
        }
        impl PartialEq<$t> for Value {
            fn eq(&self, v: &$t) -> bool {
                *self == v.to_value()
            }
        }
    )*};
}
numbers!(Int:i8,i16,i32,i64,isize);
numbers!(UInt:u8,u16,u32,u64,usize);
numbers!(Float:f32,f64);
impl PartialEq<&str> for Value {
    fn eq(&self, v: &&str) -> bool {
        self.as_str() == Some(*v)
    }
}
impl PartialEq<String> for Value {
    fn eq(&self, v: &String) -> bool {
        self.as_str() == Some(v)
    }
}
impl PartialEq<bool> for Value {
    fn eq(&self, v: &bool) -> bool {
        self.as_bool() == Some(*v)
    }
}

/// Construct native records and arrays from Rust expressions, without serialization.
#[macro_export]
macro_rules! native {
    (@object $out:ident ,) => {};
    (@object $out:ident) => {};
    (@object $out:ident $key:literal : {$($value:tt)*}, $($rest:tt)*) => {
        $out.insert($key.into(),$crate::native!({$($value)*})); $crate::native!(@object $out $($rest)*);
    };
    (@object $out:ident $key:literal : [$($value:tt)*], $($rest:tt)*) => {
        $out.insert($key.into(),$crate::native!([$($value)*])); $crate::native!(@object $out $($rest)*);
    };
    (@object $out:ident $key:literal : null, $($rest:tt)*) => {
        $out.insert($key.into(),$crate::payload::Value::Null); $crate::native!(@object $out $($rest)*);
    };
    (@object $out:ident $key:literal : $value:expr, $($rest:tt)*) => {
        $out.insert($key.into(),$crate::payload::ToValue::to_value(&$value)); $crate::native!(@object $out $($rest)*);
    };
    (@array $out:ident ,) => {};
    (@array $out:ident) => {};
    (@array $out:ident {$($value:tt)*}, $($rest:tt)*) => {
        $out.push($crate::native!({$($value)*})); $crate::native!(@array $out $($rest)*);
    };
    (@array $out:ident [$($value:tt)*], $($rest:tt)*) => {
        $out.push($crate::native!([$($value)*])); $crate::native!(@array $out $($rest)*);
    };
    (@array $out:ident null, $($rest:tt)*) => {
        $out.push($crate::payload::Value::Null); $crate::native!(@array $out $($rest)*);
    };
    (@array $out:ident $value:expr, $($rest:tt)*) => {
        $out.push($crate::payload::ToValue::to_value(&$value)); $crate::native!(@array $out $($rest)*);
    };
    ({$($fields:tt)*}) => {{
        #[allow(unused_mut)] let mut fields=::std::collections::BTreeMap::new();
        $crate::native!(@object fields $($fields)*,); $crate::payload::Value::Object(fields)
    }};
    ([$($items:tt)*]) => {{
        #[allow(unused_mut)] let mut items=::std::vec::Vec::new();
        $crate::native!(@array items $($items)*,); $crate::payload::Value::Array(items)
    }};
    (null) => {$crate::payload::Value::Null};
    ($value:expr) => {$crate::payload::ToValue::to_value(&$value)};
}

pub trait FromValue: Sized {
    fn from_value(value: Value) -> Result<Self, String>;
}
fn mismatch(expected: &str, value: &Value) -> String {
    format!("Expected {expected} in engine response, got {value:?}")
}
impl FromValue for Value {
    fn from_value(v: Value) -> Result<Self, String> {
        Ok(v)
    }
}
impl FromValue for String {
    fn from_value(v: Value) -> Result<Self, String> {
        if let Value::String(s) = v {
            Ok(s)
        } else {
            Err(mismatch("string", &v))
        }
    }
}
impl FromValue for bool {
    fn from_value(v: Value) -> Result<Self, String> {
        v.as_bool().ok_or_else(|| mismatch("boolean", &v))
    }
}
impl FromValue for u64 {
    fn from_value(v: Value) -> Result<Self, String> {
        v.as_u64().ok_or_else(|| mismatch("unsigned integer", &v))
    }
}
impl FromValue for usize {
    fn from_value(v: Value) -> Result<Self, String> {
        u64::from_value(v)?
            .try_into()
            .map_err(|_| "Engine count exceeds usize".into())
    }
}
impl FromValue for i64 {
    fn from_value(v: Value) -> Result<Self, String> {
        v.as_i64().ok_or_else(|| mismatch("integer", &v))
    }
}
impl<T: FromValue> FromValue for Vec<T> {
    fn from_value(v: Value) -> Result<Self, String> {
        if let Value::Array(a) = v {
            a.into_iter().map(T::from_value).collect()
        } else {
            Err(mismatch("array", &v))
        }
    }
}
impl<T: FromValue> FromValue for Option<T> {
    fn from_value(v: Value) -> Result<Self, String> {
        if v.is_null() {
            Ok(None)
        } else {
            T::from_value(v).map(Some)
        }
    }
}
pub fn fields(v: Value) -> Result<BTreeMap<String, Value>, String> {
    if let Value::Object(fields) = v {
        Ok(fields)
    } else {
        Err(mismatch("record", &v))
    }
}
pub fn field<T: FromValue + Default>(
    fields: &mut BTreeMap<String, Value>,
    name: &str,
) -> Result<T, String> {
    fields
        .remove(name)
        .map(T::from_value)
        .unwrap_or_else(|| Ok(T::default()))
        .map_err(|e| format!("{name}: {e}"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::Reply;
    #[test]
    fn native_records_keep_integer_precision_and_validate_reply_types() {
        let p = native!({"id":u64::MAX,"precise":9007199254740993_i64,"nested":[null,true,{"name":"温度"}]});
        assert_eq!(p["id"].as_u64(), Some(u64::MAX));
        assert_eq!(p["precise"].as_i64(), Some(9007199254740993));
        assert_eq!(p["nested"][2]["name"], "温度");
        assert!(Reply::from_value(native!({"ok":"true"})).is_err());
        assert!(Reply::from_value(native!({})).is_err());
        assert!(Reply::from_value(native!({"ok":true,"snapshot":{"page":{"total":-1}}})).is_err());
        assert!(Reply::from_value(native!({"ok":true,"snapshot":{"loaded":1}})).is_err());
        let reply = Reply::from_value(
            native!({"ok":false,"error":"failed","data":{"output":"before failure"}}),
        )
        .unwrap();
        assert!(!reply.ok && reply.error == "failed");
        assert_eq!(reply.data.unwrap()["output"], "before failure");
    }
}
