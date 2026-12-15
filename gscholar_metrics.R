# Scholarly metrics for the home page: citations, h-index, i10-index and
# publications from Google Scholar and OpenAlex, current values plus one value
# per year. Run daily by gscholar_publish.sh, which publishes the output to the
# `gscholar` branch:
#   metrics.json          what the home page reads
#   metrics_history.csv   one row per source per day (grows over time)
#
# Google Scholar no longer lets scripts open its per-paper pages, so its past
# h-index and i10-index cannot be rebuilt: those lines start on 2026-12-15 and
# grow from the daily rows in metrics_history.csv. Its citations per year come
# from the profile. OpenAlex gives each paper's citations per year, so its
# whole series is rebuilt on every run.

suppressPackageStartupMessages({
  library(scholar)
  library(jsonlite)
})

gs_id    <- "3FHDoL0AAAAJ"
orcid    <- "0000-0002-1146-6426"
out_dir  <- Sys.getenv("GSCHOLAR_DIR", ".")
hist_csv <- file.path(out_dir, "metrics_history.csv")
json_out <- file.path(out_dir, "metrics.json")
today    <- Sys.Date()
this_year <- as.integer(format(today, "%Y"))

# OpenAlex record types that count as publications (leaves out datasets,
# study registrations and the like, some of which are misattributed).
oa_types <- c("article", "book", "book-chapter", "review", "book-review")

h_index <- function(x) {
  x <- sort(x, decreasing = TRUE)
  sum(x >= seq_along(x))
}

# ---- Google Scholar ---------------------------------------------------------
prof <- get_profile(gs_id)
pubs <- get_publications(gs_id)
cit  <- get_citation_history(gs_id)
gs_now <- list(
  citations    = as.integer(prof$total_cites),
  h_index      = as.integer(prof$h_index),
  i10_index    = as.integer(prof$i10_index),
  publications = nrow(pubs)
)
if (any(is.na(unlist(gs_now))) || gs_now$citations <= 0) {
  stop("Google Scholar returned no usable profile values")
}

# ---- OpenAlex ---------------------------------------------------------------
oa_get <- function(url) fromJSON(url, simplifyVector = FALSE)
author <- oa_get(paste0("https://api.openalex.org/authors/orcid:", orcid))
works <- oa_get(paste0(
  "https://api.openalex.org/works?filter=author.id:", basename(author$id),
  "&per-page=200&select=id,publication_year,type,cited_by_count,counts_by_year"
))$results
works <- Filter(function(w) isTRUE(w$type %in% oa_types), works)
if (length(works) == 0) stop("OpenAlex returned no works")

oa_cites <- vapply(works, function(w) as.numeric(w$cited_by_count), numeric(1))
oa_now <- list(
  citations    = as.integer(sum(oa_cites)),
  h_index      = h_index(oa_cites),
  i10_index    = sum(oa_cites >= 10),
  publications = length(works)
)

# Each work's cumulative citations at the end of every year. Citations older
# than OpenAlex's yearly window count from the publication year on.
oa_cumulative <- function(w, years) {
  cby <- w$counts_by_year
  yrs <- vapply(cby, function(c) as.numeric(c$year), numeric(1))
  n   <- vapply(cby, function(c) as.numeric(c$cited_by_count), numeric(1))
  older <- max(0, as.numeric(w$cited_by_count) - sum(n))
  start <- if (is.null(w$publication_year)) -Inf else w$publication_year
  vapply(years, function(y) if (y < start) 0 else older + sum(n[yrs <= y]), numeric(1))
}

# ---- Daily history ----------------------------------------------------------
snap <- data.frame(
  date   = format(today),
  source = c("google_scholar", "openalex"),
  citations    = c(gs_now$citations, oa_now$citations),
  h_index      = c(gs_now$h_index, oa_now$h_index),
  i10_index    = c(gs_now$i10_index, oa_now$i10_index),
  publications = c(gs_now$publications, oa_now$publications),
  stringsAsFactors = FALSE
)
hist <- if (file.exists(hist_csv)) read.csv(hist_csv, stringsAsFactors = FALSE) else snap[0, ]
hist <- rbind(hist[hist$date != format(today), ], snap)
hist <- hist[order(hist$date, hist$source), ]

# ---- Yearly series ----------------------------------------------------------
first_year <- min(c(cit$year[cit$cites > 0],
                    unlist(lapply(works, function(w) vapply(w$counts_by_year, function(c) as.numeric(c$year), numeric(1)))),
                    this_year))
years <- seq(first_year, this_year)

# Google Scholar citations: running total of citations per year; the current
# year uses the profile total, which also counts citations without a year.
gs_cit <- vapply(years, function(y) sum(cit$cites[cit$year <= y]), numeric(1))
gs_cit[years == this_year] <- max(gs_cit[years == this_year], gs_now$citations)

# Google Scholar h-index and i10-index: the last daily value of each year.
gs_rows <- hist[hist$source == "google_scholar", ]
gs_last <- function(col) vapply(years, function(y) {
  v <- gs_rows[[col]][substr(gs_rows$date, 1, 4) == as.character(y)]
  if (length(v)) v[length(v)] else NA_real_
}, numeric(1))

m <- do.call(rbind, lapply(works, oa_cumulative, years = years))
oa_cit <- colSums(m)
oa_h   <- apply(m, 2, h_index)
oa_i10 <- colSums(m >= 10)

# Years before the first citation are left empty rather than drawn as zeros.
gs_has <- gs_cit > 0
oa_has <- oa_cit > 0
blank <- function(x, keep) { x[!keep] <- NA; I(as.numeric(x)) }

res <- list(
  updated = format(today),
  current = list(google_scholar = gs_now, openalex = oa_now),
  years   = I(years),
  series  = list(
    citations = list(google_scholar = blank(gs_cit, gs_has),         openalex = blank(oa_cit, oa_has)),
    h_index   = list(google_scholar = blank(gs_last("h_index"), TRUE),   openalex = blank(oa_h, oa_has)),
    i10_index = list(google_scholar = blank(gs_last("i10_index"), TRUE), openalex = blank(oa_i10, oa_has))
  )
)

# Write to temporary files first so a failed run never leaves half a file.
tmp_json <- paste0(json_out, ".tmp")
tmp_csv  <- paste0(hist_csv, ".tmp")
writeLines(toJSON(res, auto_unbox = TRUE, na = "null", digits = NA, pretty = TRUE), tmp_json)
write.csv(hist, tmp_csv, row.names = FALSE)
invisible(file.rename(tmp_json, json_out))
invisible(file.rename(tmp_csv, hist_csv))
cat("metrics: Google Scholar", unlist(gs_now), "| OpenAlex", unlist(oa_now), "\n")
