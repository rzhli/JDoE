use crate::payload::{self, FromValue, Value};

#[derive(Clone, Debug, Default)]
pub struct Snapshot {
    pub table_generation: u64,
    pub title: String,
    pub loaded: bool,
    pub columns: Vec<Column>,
    pub page: Page,
    pub rows_panel: RowCounts,
    pub table_scripts: Vec<TableScript>,
    pub script_groups: Vec<Value>,
    pub table_variables: Vec<TableVariable>,
    pub filter_views: Vec<Value>,
    pub data_filter: Value,
    pub data_filter_open: bool,
    pub table_options: Value,
    pub column_options: Value,
    pub import_warnings: Vec<String>,
    pub platforms: Vec<Platform>,
    pub recent_files: Vec<String>,
    pub samples: Vec<Sample>,
    pub report: Report,
    pub report_text: String,
    pub plot_paths: Vec<String>,
    pub plot_error: String,
    pub script: String,
}

#[derive(Clone, Debug, Default)]
pub struct Column {
    pub name: String,
    pub kind: String,
    pub modeling: String,
    pub data_type: String,
    pub editable: bool,
}

#[derive(Clone, Debug, Default)]
pub struct Page {
    // Retain the complete page contract; the grid currently uses Snapshot.columns.
    #[allow(dead_code)]
    pub columns: Vec<String>,
    pub rows: Vec<Vec<String>>,
    pub states: Vec<String>,
    pub colors: Vec<usize>,
    pub markers: Vec<usize>,
    pub total: usize,
    pub offset: usize,
    pub limit: usize,
}

#[derive(Clone, Debug, Default)]
pub struct RowCounts {
    pub rows: usize,
    pub selected: usize,
    pub excluded: usize,
    pub hidden: usize,
    pub labeled: usize,
}

#[derive(Clone, Debug, Default)]
pub struct TableScript {
    pub name: String,
    pub source: String,
}

#[derive(Clone, Debug, Default)]
pub struct TableVariable {
    pub name: String,
    pub value: String,
}

#[derive(Clone, Debug, Default)]
pub struct Sample {
    pub name: String,
    pub path: String,
    pub kind: String,
}

#[derive(Clone, Debug, Default)]
pub struct Platform {
    pub name: String,
    pub label: String,
    pub roles: Vec<Role>,
}

#[derive(Clone, Debug, Default)]
pub struct Role {
    pub key: String,
    pub label: String,
    pub min: i64,
    pub max: i64,
    pub kinds: String,
}

#[derive(Clone, Debug, Default)]
pub struct Report {
    pub ok: bool,
    pub title: String,
    // Retain report metadata for callers even when the view only renders nodes.
    #[allow(dead_code)]
    pub platform: String,
    pub nodes: Vec<ReportNode>,
    #[allow(dead_code)]
    pub error: String,
}

#[derive(Clone, Debug, Default)]
pub struct ReportNode {
    pub id: usize,
    pub kind: String,
    pub depth: usize,
    pub text: String,
    pub columns: Vec<String>,
    pub rows: Vec<Vec<String>>,
    pub plot: Option<usize>,
    pub meta: Value,
}

#[derive(Debug)]
pub struct Reply {
    pub ok: bool,
    pub message: String,
    pub error: String,
    pub snapshot: Option<Snapshot>,
    pub data: Option<Value>,
}

/// End of a flat report subtree. Used for both disclosure and recursive rendering.
pub fn subtree_end(nodes: &[ReportNode], start: usize, end: usize) -> usize {
    (start + 1..end)
        .find(|&i| nodes[i].depth <= nodes[start].depth)
        .unwrap_or(end)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn report_subtrees_do_not_hide_siblings() {
        let nodes: Vec<_> = [0, 1, 2, 2, 1, 2, 0]
            .into_iter()
            .map(|depth| ReportNode {
                depth,
                ..Default::default()
            })
            .collect();
        assert_eq!(subtree_end(&nodes, 0, nodes.len()), 6);
        assert_eq!(subtree_end(&nodes, 1, 6), 4);
        assert_eq!(subtree_end(&nodes, 4, 6), 6);
    }
}

// Read owned records obtained from jlrs. Optional fields retain their defaults;
// present fields with incorrect types are errors rather than silent coercions.
macro_rules! record {
    ($ty:ty {$($field:ident: $name:literal),* $(,)?}) => {
        impl FromValue for $ty {
            fn from_value(value: Value) -> Result<Self, String> {
                let mut fields = payload::fields(value)?;
                Ok(Self {
                    $($field: payload::field(&mut fields, $name)?),*
                })
            }
        }
    };
}
record!(Snapshot {
    table_generation: "table_generation",
    title: "title",
    loaded: "loaded",
    columns: "columns",
    page: "page",
    rows_panel: "rows_panel",
    table_scripts: "table_scripts",
    script_groups: "script_groups",
    table_variables: "table_variables",
    filter_views: "filter_views",
    data_filter: "data_filter",
    data_filter_open: "data_filter_open",
    table_options: "table_options",
    column_options: "column_options",
    import_warnings: "import_warnings",
    platforms: "platforms",
    recent_files: "recent_files",
    samples: "samples",
    report: "report",
    report_text: "report_text",
    plot_paths: "plot_paths",
    plot_error: "plot_error",
    script: "script"
});
record!(Column {
    name: "name",
    kind: "kind",
    modeling: "modeling",
    data_type: "type",
    editable: "editable"
});
record!(Page {
    columns: "columns",
    rows: "rows",
    states: "states",
    colors: "colors",
    markers: "markers",
    total: "total",
    offset: "offset",
    limit: "limit"
});
record!(RowCounts {
    rows: "rows",
    selected: "selected",
    excluded: "excluded",
    hidden: "hidden",
    labeled: "labeled"
});
record!(TableScript {
    name: "name",
    source: "source"
});
record!(TableVariable {
    name: "name",
    value: "value"
});
record!(Sample {
    name: "name",
    path: "path",
    kind: "kind"
});
record!(Platform {
    name: "name",
    label: "label",
    roles: "roles"
});
record!(Role {
    key: "key",
    label: "label",
    min: "min",
    max: "max",
    kinds: "kinds"
});
record!(Report {
    ok: "ok",
    title: "title",
    platform: "platform",
    nodes: "nodes",
    error: "error"
});
record!(ReportNode {
    id: "id",
    kind: "kind",
    depth: "depth",
    text: "text",
    columns: "columns",
    rows: "rows",
    plot: "plot",
    meta: "meta"
});
impl FromValue for Reply {
    fn from_value(value: Value) -> Result<Self, String> {
        let mut fields = payload::fields(value)?;
        let ok = fields
            .remove("ok")
            .ok_or("Missing engine response status")?;
        Ok(Self {
            ok: bool::from_value(ok)?,
            message: payload::field(&mut fields, "message")?,
            error: payload::field(&mut fields, "error")?,
            snapshot: payload::field(&mut fields, "snapshot")?,
            data: payload::field(&mut fields, "data")?,
        })
    }
}
