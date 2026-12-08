# validate.R — self-check for PKNCA documentation examples
# Run: source("validate.R")  or  Rscript validate.R
#
# Checks that key documented examples produce numerically correct output.
# Prints PASS / FAIL for each check. Exit code 1 if any FAILs.

library(PKNCA)
library(dplyr)

n_pass <- 0L
n_fail <- 0L

check <- function(label, actual, expected, tol = 0.05) {
  # tol: relative tolerance (5%)
  ok <- isTRUE(all.equal(actual, expected, tolerance = tol, scale = abs(expected)))
  if (ok) {
    cat(sprintf("  PASS  %s  (%.4g)\n", label, actual))
    n_pass <<- n_pass + 1L
  } else {
    cat(sprintf("  FAIL  %s  expected ~%.4g, got %.4g\n", label, expected, actual))
    n_fail <<- n_fail + 1L
  }
}

cat("=== Intravascular (Indometh) ===\n")
{
  d_conc <- as.data.frame(Indometh)
  d_dose <- data.frame(Subject = unique(d_conc$Subject), dose = 25, time = 0)

  o_conc <- PKNCAconc(d_conc, conc ~ time | Subject)
  o_dose <- PKNCAdose(d_dose, dose ~ time | Subject, route = "intravascular")
  # Indometh: first sample is at t=0.25h (no t=0 measurement).
  # Use impute="start_conc0" to add conc=0 at t=0, enabling interval start=0.
  # Note: this slightly underestimates AUClast vs. C0 back-extrapolation.
  o_data <- PKNCAdata(o_conc, o_dose,
    intervals = data.frame(
      start = 0, end = Inf,
      auclast = TRUE, aucinf.obs = TRUE, half.life = TRUE,
      cmax = TRUE, cl.inf.obs = TRUE
    ),
    impute = "start_conc0"
  )
  res <- pk.nca(o_data)
  df  <- as.data.frame(res)

  get_mean <- function(param) {
    mean(df$PPORRES[df$PPTESTCD == param], na.rm = TRUE)
  }

  # Reference values computed from Indometh with start_conc0 imputation:
  # AUClast ≈ 2.45, half-life ≈ 2.44 h (mean across 6 subjects), cmax ≈ 2.08
  check("IV: mean AUClast",   get_mean("auclast"),  2.45, tol = 0.10)
  check("IV: mean half.life", get_mean("half.life"), 2.44, tol = 0.20)
  check("IV: mean cmax",      get_mean("cmax"),      2.08, tol = 0.10)
  check("IV: n subjects",     nrow(df[df$PPTESTCD == "auclast", ]), 6, tol = 0)

  # cl.inf.obs requires aucinf.obs which requires lambda.z — check it is computed
  cl_n <- sum(!is.na(df$PPORRES[df$PPTESTCD == "cl.inf.obs"]))
  check("IV: cl.inf.obs computed for all 6 subjects", cl_n, 6, tol = 0)
}

cat("\n=== Extravascular (Theoph) ===\n")
{
  d_conc <- as.data.frame(Theoph) |> rename(time = Time, subject = Subject)
  d_dose <- Theoph |> as.data.frame() |>
    group_by(Subject) |>
    summarise(dose = Dose[1] * Wt[1], .groups = "drop") |>
    rename(subject = Subject) |>
    mutate(time = 0)

  o_conc <- PKNCAconc(d_conc, conc ~ time | subject)
  o_dose <- PKNCAdose(d_dose, dose ~ time | subject, route = "extravascular")
  o_data <- PKNCAdata(o_conc, o_dose, intervals = data.frame(
    start = 0, end = Inf,
    cmax = TRUE, tmax = TRUE, auclast = TRUE,
    aucinf.obs = TRUE, half.life = TRUE, cl.inf.obs = TRUE
  ))
  res <- pk.nca(o_data)
  df  <- as.data.frame(res)

  get_mean <- function(param) {
    mean(df$PPORRES[df$PPTESTCD == param], na.rm = TRUE)
  }

  # Reference values from Theoph dataset (well-characterised):
  # Cmax ≈ 8–10 mg/L, Tmax ≈ 1.5–2 h, AUClast ≈ 100–115 h·mg/L, t1/2 ≈ 7–9 h
  check("EV: mean cmax",      get_mean("cmax"),     9.0, tol = 0.15)
  check("EV: mean tmax",      get_mean("tmax"),     1.8, tol = 0.40)
  check("EV: mean auclast",   get_mean("auclast"), 105,  tol = 0.15)
  check("EV: mean half.life", get_mean("half.life"), 8.0, tol = 0.20)
  check("EV: n subjects",     nrow(df[df$PPTESTCD == "cmax", ]), 12, tol = 0)
}

cat("\n=== Options system ===\n")
{
  # Confirm PKNCA.options() returns expected defaults
  opts <- PKNCA.options()
  check("options: min.hl.points default",    opts$min.hl.points,    3,   tol = 0)
  check("options: max.aucinf.pext default",  opts$max.aucinf.pext,  20,  tol = 0)
  check("options: min.hl.r.squared default", opts$min.hl.r.squared, 0.9, tol = 0)
}

cat("\n=== Parameter registry ===\n")
{
  cols <- get.interval.cols()
  # Check key parameters are registered
  required_params <- c("auclast", "aucinf.obs", "half.life", "lambda.z",
                        "cmax", "tmax", "cl.inf.obs", "vz.inf.obs", "mrt.iv.last",
                        "cav.last", "aucivint.inf.obs", "ratio.cmax", "mr.cmax")
  for (p in required_params) {
    present <- p %in% names(cols)
    if (present) {
      cat(sprintf("  PASS  param registered: %s\n", p))
      n_pass <- n_pass + 1L
    } else {
      cat(sprintf("  FAIL  param NOT registered: %s\n", p))
      n_fail <- n_fail + 1L
    }
  }
}

cat("\n=== Parameter names, ratios, and metabolite ratios ===\n")
{
  renames <- pknca_parameter_renames()
  check("renames: cl.obs is now cl.inf.obs",
        as.numeric(renames$current[renames$historical == "cl.obs"] == "cl.inf.obs"), 1, tol = 0)
  rules <- pknca_parameter_rules()
  check("rules: ratio bases",
        length(strsplit(rules$bases[rules$prefix == "ratio"], ", ")[[1]]), 38, tol = 0)

  # Metabolite ratio of the Secondary Parameters chapter
  times_profile <- c(0, 1, 2, 4, 8, 12, 24)
  d_conc_met <- data.frame(
    subject = 1,
    Analyte = rep(c("parent", "metabolite"), each = 7),
    time    = rep(times_profile, 2),
    conc    = c(0, 4.1, 5.0, 4.2, 2.6, 1.6, 0.4,
                0, 0.6, 1.1, 1.4, 1.2, 0.9, 0.3)
  )
  units_for_analyte <- function(analyte, mw) {
    cbind(
      Analyte = analyte,
      pknca_units_table(
        concu = "ng/mL", timeu = "hr",
        conversions = data.frame(
          PPORRESU = c("ng/mL", "hr*ng/mL"),
          PPSTRESU = c("nmol/L", "hr*nmol/L"),
          conversion_factor = 1000 / mw
        )
      )
    )
  }
  df_met <- suppressMessages(as.data.frame(pk.nca(PKNCAdata(
    PKNCAconc(d_conc_met, conc ~ time | Analyte + subject),
    PKNCAdose(data.frame(subject = 1, time = 0, dose = 100), dose ~ time | subject),
    intervals = data.frame(Analyte = c("parent", "metabolite"), start = 0, end = Inf,
                           cmax = TRUE, mr.cmax = c(FALSE, TRUE)),
    group_ref = data.frame(Analyte = "parent"),
    units = rbind(units_for_analyte("parent", 325.8),
                  units_for_analyte("metabolite", 341.8))
  ))))
  is_mr <- df_met$PPTESTCD == "mr.cmax" & df_met$Analyte == "metabolite"
  check("secondary: mr.cmax (mass ratio)", df_met$PPORRES[is_mr], 0.28, tol = 0.001)
  check("secondary: mr.cmax (molar ratio)", df_met$PPSTRES[is_mr], 0.28 * 325.8 / 341.8, tol = 0.001)
}

cat("\n=== Bug fixes shown in the chapters ===\n")
{
  # AUC above a threshold interpolates the crossings (AUC chapter)
  check("aucabove: linear, two peaks above 2",
        as.numeric(pk.calc.aucabove(c(0, 6, 3, 1, 5, 3, 1), c(0, 1, 2, 4, 6, 8, 12),
                                    conc_above = 2, method = "linear")),
        11.58333, tol = 0.0001)

  # Variable-rate infusion: MRT correction is the dose-weighted mean input time
  d_conc_vr <- as.data.frame(Indometh) |>
    filter(Subject == "1") |>
    mutate(Subject = as.character(Subject))
  d_vr <- as.data.frame(pk.nca(PKNCAdata(
    PKNCAconc(d_conc_vr, conc ~ time | Subject),
    PKNCAdose(data.frame(Subject = "1", time = c(0, 0.5), dose = c(10, 15), rate = c(20, 10)),
              dose ~ time | Subject, route = "intravascular", rate = "rate"),
    intervals = data.frame(start = 0, end = Inf, mrt.last = TRUE, mrt.iv.last = TRUE),
    impute = "start_conc0"
  )))
  check("IV: mrt.last - mrt.iv.last for two infusion rows",
        d_vr$PPORRES[d_vr$PPTESTCD == "mrt.last"] - d_vr$PPORRES[d_vr$PPTESTCD == "mrt.iv.last"],
        0.85, tol = 0.0001)

  # A numeric BLQ replacement after Tlast is Tlast and Clast (Extravascular chapter)
  d_blq <- as.data.frame(Theoph) |>
    filter(Subject == "1") |>
    rename(time = Time, subject = Subject) |>
    mutate(subject = as.character(subject), conc = ifelse(time > 24, 0, conc))
  d_blq_res <- as.data.frame(pk.nca(PKNCAdata(
    PKNCAconc(d_blq, conc ~ time | subject),
    PKNCAdose(data.frame(subject = "1", time = 0, dose = 319.992), dose ~ time | subject),
    intervals = data.frame(start = 0, end = Inf, clast.obs = TRUE, aucinf.obs = TRUE),
    options = list(conc.blq = list(first = "keep", middle = "drop", last = 0.5))
  )))
  check("BLQ: clast.obs is the replaced value",
        d_blq_res$PPORRES[d_blq_res$PPTESTCD == "clast.obs"], 0.5, tol = 0)
  check("BLQ: aucinf.obs from the replaced Clast",
        d_blq_res$PPORRES[d_blq_res$PPTESTCD == "aucinf.obs"], 122.07, tol = 0.001)

  # Volumes follow their observation when imputation adds one (Imputation chapter)
  d_urine_imp <- data.frame(Subject = 1, time = c(2, 4, 8), duration = c(2, 4, 16),
                            conc = c(100, 50, 25), volume = c(1, 2, 4))
  d_urine_res <- as.data.frame(pk.nca(PKNCAdata(
    PKNCAconc(d_urine_imp, conc ~ time | Subject, volume = "volume", duration = "duration"),
    intervals = data.frame(start = 0, end = 24, ae = TRUE),
    impute = "start_conc0"
  )))
  check("imputation: ae with an imputed start", d_urine_res$PPORRES, 300, tol = 0)
}

cat(sprintf("\n--- Results: %d passed, %d failed ---\n", n_pass, n_fail))
if (n_fail > 0) {
  message(sprintf("%d check(s) FAILED", n_fail))
  quit(status = 1)
} else {
  message("All checks passed.")
}
