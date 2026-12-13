"""Build a report from the observed-design diagnostics; no measurements are fitted."""
function existing_design_report(result; language::Symbol = :en)
    r = result
    label(en, zh) = language == :zh ? zh : en
    finite(x) = isfinite(x) ? x : missing
    summary = Any[
        Any[label("Total table rows", "数据表总行数"), r.total_rows],
        Any[label("Excluded rows", "排除行数"), r.excluded],
        Any[label("Incomplete factor/block rows", "因子/区组缺失行数"), length(r.incomplete)],
        Any[label("Design runs used", "实际使用试验数"), r.n],
        Any[label("Parameters including intercept", "参数数（含截距）"), r.parameters],
        Any[label("Model rank", "模型秩"), r.rank],
        Any[label("Residual degrees of freedom", "残差自由度"), r.df_error],
        Any[label("Sum of leverages", "杠杆值之和"), sum(r.leverage)],
        Any[label("Anticipated RMSE", "预期 RMSE"), r.rmse],
        Any[label("Significance level", "显著性水平"), r.alpha],
    ]
    children = ReportNode[
        OutlineNode(label("Design Summary", "设计摘要"), TableNode([label("Statistic", "统计量"), label("Value", "值")], summary)),
        TextNode(label("Only complete, non-excluded factor/block rows are used; response columns do not determine the sample.",
            "只使用因子和区组完整且未排除的行；响应列的缺失不影响设计评价。")),
        OutlineNode(label("Region and Fixed Block", "因子区域与固定区组"), ReportNode[
            TableNode([label("Factor", "因子"), label("Low (-1)", "低值（−1）"), label("High (+1)", "高值（+1）")],
                Any[Any[f.name, f.low, f.high] for f in r.factors if f.kind == :continuous]),
            TextNode(isempty(r.block) ? label("No fixed Block.", "无固定区组。") :
                label("Fixed Block: ", "固定区组：") * r.block * " = " * join(r.block_levels, ", ") *
                label("; prediction: ", "；预测：") * (r.block_level === nothing ? label("equal-block mean", "区组等权平均") : string(r.block_level))),
            TextNode(label("Products use coded factors without sample-mean centering. Block adds main effects only.",
                "乘积项使用编码因子，不按样本均值再中心化。区组仅加入主效应。")),
        ]),
    ]
    description = r.power_mode == :effect ?
        label("Effect magnitude: main/interaction coefficient = magnitude/2; square coefficient = magnitude.",
              "效应大小模式：主效应/交互项系数=效应大小÷2；平方项系数=效应大小。") :
        label("Coefficient mode: the specified coefficient applies to every experimental term.",
              "系数模式：所有实验因子项使用指定的预期系数。")
    push!(children, OutlineNode(label("Power and Estimation", "功效与参数估计"), ReportNode[
        TextNode(description * " " * label("Magnitude: ", "设定值：") * string(r.magnitude)),
        TextNode(label("Intercept and fixed-Block power are not calculated. Relative SE assumes RMSE=1; VIF and Ri² are for each coded matrix column.",
            "不计算截距和固定区组的功效。相对标准误按 RMSE=1 计算；VIF 与 Ri² 针对各编码矩阵列。")),
        TableNode([label("Term", "项"), label("Relative SE", "相对标准误"), label("SE", "标准误"), "VIF", "Ri²", label("Coefficient", "预期系数"), label("Power", "功效")],
            Any[Any[r.term_names[i], r.relative_std_error[i], r.standard_error[i], finite(r.vif[i]), finite(r.ri2[i]), finite(r.coefficients[i]), finite(r.power[i])] for i in eachindex(r.term_names)]),
    ]))
    push!(children, OutlineNode(label("Run Leverage", "逐行杠杆值"), ReportNode[
        PlotNode(PlotSpec(:design_leverage; data=Dict("x" => r.rows, "y" => r.leverage),
            options=Dict("xlabel" => label("Original table row", "原始表行号"), "ylabel" => label("Leverage", "杠杆值")))),
        TableNode([label("Original table row", "原始表行号"), label("Leverage", "杠杆值")], Any[Any[r.rows[i], r.leverage[i]] for i in eachindex(r.rows)]),
    ]))
    push!(children, OutlineNode(label("Prediction Variance and FDS", "预测方差与空间比例图"), ReportNode[
        TextNode(label("Variance is Var(predicted mean)/RMSE². Average is exact over the independent uniform factor region; FDS is a reproducible Monte Carlo estimate.",
            "方差为预测均值方差÷RMSE²。平均值按各因子独立均匀区域精确积分；FDS 为可复现的蒙特卡洛估计。")),
        TableNode([label("Statistic", "统计量"), label("Value", "值")], Any[
            Any[label("Average relative prediction variance", "平均相对预测方差"), r.average_variance],
            Any[label("Relative variance at 80% FDS", "80% 空间比例处的相对方差"), r.variance_at_80],
            Any[label("Sampled maximum (not a region bound)", "抽样最大值（非区域上界）"), r.sampled_maximum_variance],
            Any[label("Region samples", "区域抽样点数"), r.samples], Any[label("Random seed", "随机种子"), r.seed]]),
        PlotNode(PlotSpec(:design_fds; data=Dict("x" => r.fds_fractions, "y" => r.fds_variance),
            options=Dict("xlabel" => label("Fraction of Design Space", "设计空间比例"), "ylabel" => label("Relative prediction variance", "相对预测方差")))),
    ]))
    push!(children, OutlineNode(label("Correlations of Parameter Estimates", "参数估计相关矩阵"), ReportNode[
        TextNode(label("Correlations are derived from (X'X)^(-1), not correlations of the observed factor columns.",
            "由 (X'X)⁻¹ 计算参数估计的相关系数。")),
        PlotNode(PlotSpec(:color_map_correlations; data=Dict("names" => r.term_names, "matrix" => r.correlation))),
        TableNode(vcat([label("Term", "项")], r.term_names), Any[Any[r.term_names[i], r.correlation[i,:]...] for i in eachindex(r.term_names)]),
    ]))
    !isempty(r.incomplete) && push!(children, TextNode(label("Incomplete rows omitted: ", "跳过的缺失行：") * join(r.incomplete, ", ")))
    return AnalysisReport(:DOE, Dict(:design => :evaluate_existing, :evaluation => r),
        OutlineNode(label("Evaluate Existing Design", "评估已有设计"), children))
end
