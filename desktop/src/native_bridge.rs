//! Direct, GC-rooted conversion between owned Rust values and Julia values.
use crate::payload::Value as Payload;
use jlrs::memory::target::frame::GcFrame;
use jlrs::{
    data::{
        layout::bool::Bool,
        managed::array::{
            data::accessor::{Accessor, AccessorMut},
            dimensions::Dims,
        },
    },
    prelude::*,
};

fn error(value: impl std::fmt::Debug) -> String {
    format!("Julia object conversion: {value:?}")
}
const MAX_DEPTH: usize = 128;

fn string_from_julia(value: JuliaString<'_>) -> Result<String, String> {
    // jlrs::JuliaString::as_str currently reads a C string, truncating at NUL.
    // Julia strings are length-delimited; preserve every byte and validate UTF-8.
    std::str::from_utf8(value.as_bytes())
        .map(str::to_owned)
        .map_err(error)
}

pub fn to_julia<'scope>(
    frame: &mut GcFrame<'scope>,
    object_type: Value<'_, 'static>,
    value: &Payload,
    depth: usize,
) -> Result<Value<'scope, 'static>, String> {
    if depth > MAX_DEPTH {
        return Err("Engine request nesting exceeds 128 levels".into());
    }
    Ok(match value {
        Payload::Null => Value::nothing(frame),
        Payload::Bool(v) => Value::new(frame, *v),
        Payload::Int(v) => Value::new(frame, *v),
        Payload::UInt(v) => Value::new(frame, *v),
        Payload::Float(v) => Value::new(frame, *v),
        Payload::String(v) => JuliaString::new(frame, v).as_value(),
        Payload::Array(values) => {
            // Transfer homogeneous numeric buffers without boxing their elements.
            if !values.is_empty() && values.iter().all(|v| matches!(v, Payload::Int(_))) {
                let data = values
                    .iter()
                    .map(|v| v.as_i64().unwrap())
                    .collect::<Vec<_>>();
                TypedArray::<i64>::from_vec(frame, data, values.len())
                    .map_err(error)?
                    .map_err(error)?
                    .as_value()
            } else if !values.is_empty() && values.iter().all(|v| matches!(v, Payload::UInt(_))) {
                let data = values
                    .iter()
                    .map(|v| v.as_u64().unwrap())
                    .collect::<Vec<_>>();
                TypedArray::<u64>::from_vec(frame, data, values.len())
                    .map_err(error)?
                    .map_err(error)?
                    .as_value()
            } else if !values.is_empty() && values.iter().all(|v| matches!(v, Payload::Float(_))) {
                let data = values
                    .iter()
                    .map(|v| v.as_f64().unwrap())
                    .collect::<Vec<_>>();
                TypedArray::<f64>::from_vec(frame, data, values.len())
                    .map_err(error)?
                    .map_err(error)?
                    .as_value()
            } else {
                let mut array = VectorAny::new_any(&mut *frame, values.len()).map_err(error)?;
                for (index, value) in values.iter().enumerate() {
                    frame.scope(|mut inner| -> Result<(), String> {
                        let value = to_julia(&mut inner, object_type, value, depth + 1)?;
                        // The newly allocated array is exclusively owned by this task.
                        // set_value performs Julia's write barrier before the child scope ends.
                        unsafe {
                            array
                                .value_data_mut()
                                .set_value(&mut inner, index, value)
                                .map_err(error)?
                                .map_err(error)?;
                        }
                        Ok(())
                    })?;
                }
                array.as_value()
            }
        }
        Payload::Object(fields) => {
            let string_type = DataType::string_type(&*frame).as_value();
            let mut names =
                Array::new_for(&mut *frame, string_type, fields.len()).map_err(error)?;
            let mut values = VectorAny::new_any(&mut *frame, fields.len()).map_err(error)?;
            for (index, (name, value)) in fields.iter().enumerate() {
                frame.scope(|mut inner| -> Result<(), String> {
                    let name = JuliaString::new(&mut inner, name).as_value();
                    let value = to_julia(&mut inner, object_type, value, depth + 1)?;
                    unsafe {
                        names
                            .value_data_mut_unchecked()
                            .set_value(&mut inner, index, name)
                            .map_err(error)?
                            .map_err(error)?;
                        values
                            .value_data_mut()
                            .set_value(&mut inner, index, value)
                            .map_err(error)?
                            .map_err(error)?;
                    }
                    Ok(())
                })?;
            }
            // Only the fixed record constructor is called; user strings are never evaluated.
            unsafe {
                object_type
                    .call(frame, [names.as_value(), values.as_value()])
                    .map_err(error)?
            }
        }
    })
}

pub fn from_julia(
    frame: &mut GcFrame<'_>,
    object_type: Value<'_, '_>,
    value: Value<'_, '_>,
    depth: usize,
) -> Result<Payload, String> {
    if depth > MAX_DEPTH {
        return Err("Engine response nesting exceeds 128 levels".into());
    }
    if value == Value::nothing(&*frame) {
        return Ok(Payload::Null);
    }
    if value.is::<Bool>() {
        return Ok(Payload::Bool(
            value.unbox::<bool>().map_err(error)?.as_bool(),
        ));
    }
    if value.is::<i64>() {
        return Ok(Payload::Int(value.unbox::<i64>().map_err(error)?));
    }
    if value.is::<u64>() {
        return Ok(Payload::UInt(value.unbox::<u64>().map_err(error)?));
    }
    if value.is::<f64>() {
        return Ok(Payload::Float(value.unbox::<f64>().map_err(error)?));
    }
    if value.is::<JuliaString>() {
        return Ok(Payload::String(string_from_julia(
            value.cast::<JuliaString>().map_err(error)?,
        )?));
    }
    if value.isa(object_type) {
        let names = value
            .get_nth_field(&mut *frame, 0)
            .map_err(error)?
            .cast::<Array>()
            .map_err(error)?;
        let values = value
            .get_nth_field(&mut *frame, 1)
            .map_err(error)?
            .cast::<Array>()
            .map_err(error)?;
        if names.n_dims() != 1
            || values.n_dims() != 1
            || names.dimensions().size() != values.dimensions().size()
        {
            return Err("Invalid engine record fields".into());
        }
        let mut fields = std::collections::BTreeMap::new();
        for index in 0..names.dimensions().size() {
            let (name, value) = frame.scope(|mut inner| -> Result<_, String> {
                // Both arrays have reference elements and are retained by the rooted record.
                let name = unsafe {
                    names
                        .value_data_unchecked()
                        .get_value(&mut inner, index)
                        .ok_or("Missing field name")?
                        .map_err(error)?
                };
                let name = string_from_julia(name.cast::<JuliaString>().map_err(error)?)?;
                let value = unsafe {
                    values
                        .value_data_unchecked()
                        .get_value(&mut inner, index)
                        .ok_or("Missing field value")?
                        .map_err(error)?
                };
                Ok((name, from_julia(&mut inner, object_type, value, depth + 1)?))
            })?;
            if fields.insert(name, value).is_some() {
                return Err("Duplicate engine response field".into());
            }
        }
        return Ok(Payload::Object(fields));
    }
    if value.is::<Array>() {
        let array = value.cast::<Array>().map_err(error)?;
        if array.n_dims() != 1 {
            return Err("Engine arrays must be vectors; matrices use vectors of rows".into());
        }
        // Read contiguous primitive buffers directly. No Julia references escape this function.
        // Check types before casting. A failed jlrs cast formats a Julia type
        // through Julia's display machinery; probing four failing casts per
        // text row made ordinary table responses take hundreds of milliseconds.
        if value.is::<TypedArray<i64>>() {
            let array = value.cast::<TypedArray<i64>>().map_err(error)?;
            return Ok(Payload::Array(
                unsafe { array.bits_data() }
                    .as_slice()
                    .iter()
                    .copied()
                    .map(Payload::Int)
                    .collect(),
            ));
        }
        if value.is::<TypedArray<u64>>() {
            let array = value.cast::<TypedArray<u64>>().map_err(error)?;
            return Ok(Payload::Array(
                unsafe { array.bits_data() }
                    .as_slice()
                    .iter()
                    .copied()
                    .map(Payload::UInt)
                    .collect(),
            ));
        }
        if value.is::<TypedArray<f64>>() {
            let array = value.cast::<TypedArray<f64>>().map_err(error)?;
            return Ok(Payload::Array(
                unsafe { array.bits_data() }
                    .as_slice()
                    .iter()
                    .copied()
                    .map(Payload::Float)
                    .collect(),
            ));
        }
        if value.is::<TypedArray<Bool>>() {
            let array = value.cast::<TypedArray<Bool>>().map_err(error)?;
            return Ok(Payload::Array(
                unsafe { array.bits_data() }
                    .as_slice()
                    .iter()
                    .map(|v| Payload::Bool(v.as_bool()))
                    .collect(),
            ));
        }
        if !array.has_value_layout() {
            return Err("Unsupported engine array element type".into());
        }
        let mut result = Vec::with_capacity(array.dimensions().size());
        for index in 0..array.dimensions().size() {
            result.push(frame.scope(|mut inner| -> Result<_, String> {
                let value = unsafe {
                    array
                        .value_data_unchecked()
                        .get_value(&mut inner, index)
                        .ok_or("Missing array value")?
                        .map_err(error)?
                };
                from_julia(&mut inner, object_type, value, depth + 1)
            })?);
        }
        return Ok(Payload::Array(result));
    }
    Err(format!(
        "Unsupported native Julia response value: {value:?}"
    ))
}
