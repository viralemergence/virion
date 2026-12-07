targets::tar_load(clo_formatted)


clo_formatted$VirusTaxHashID

clo_virus_table |>
  dplyr::filter(stringr::str_detect(Virus,"chik"))


virion_tax_table |>
  dplyr::filter(stringr::str_detect(ScientificName, "chik"))

# NCBI has virus and species entries, want just species


# curl -X GET "https://api.ncbi.nlm.nih.gov/datasets/v2/taxonomy/taxon/37124/name_report" \
# -H "Accept: application/json" \

## if no rank, then take action
req <- httr2::request("https://api.ncbi.nlm.nih.gov/datasets/v2/taxonomy/taxon/3426298/name_report") |>
  httr2::req_headers(Accept = "application/json") |>
  httr2::req_url_query(ranks = "NO_RANK")

resp <- httr2::req_perform(req)

resp |>
  httr2::resp_body_json()



### build a big ol query knowning most items are species level?

NCBI_taxa_ids <- virion_tax_table |>
  dplyr::filter(NCBIResolved == TRUE) |>
  dplyr::distinct(NCBITaxID) |>
  dplyr::pull(NCBITaxID)


# NCBI_taxa_ids[1:500] |>
#   paste(collapse = ",") |>
#   cat(file = "scripts/taxa_ids_1_1000.txt")
# 
# ## so you can query 500 ids at a time, and run 10 queries per second
# ## 5000 queries per second, so should take about 3 seconds to run the queries in parallel
# 
# 
# id_500 <- NCBI_taxa_ids[1:500] |>
#   paste(collapse = ",") |>
#   URLencode(reserved = TRUE)
# 
# req <- httr2::request("https://api.ncbi.nlm.nih.gov/datasets/v2/taxonomy/taxon/") |>
#   httr2::req_url_path_append(id_500) |>
#   httr2::req_url_path_append("name_report") |>
#   httr2::req_url_query(ranks = "NO_RANK") |>
#   httr2::req_headers(Accept = "application/json") |>
#   httr2::req_throttle(capacity = 5,fill_time_s = 1)
# 
# resp <- httr2::req_perform(req)
# 
# resp$status_code  


chunk_index_positions <- function(from, to, by){
  pos1 <- seq(from,to,by,)
  pos2 <- (pos1-1) + by
  
  # replace the last value in pos2 if too large
  if(max(pos2) > to){
    # replace with to value
    pos2[length(pos2)] <- to
  }
  
  out <- data.frame(from = pos1, to = pos2)
  
  return(out)
}


chunk_index_positions(1,14371,by = 500)

# create a query list to be run in parallel

build_ncbi_name_report_queries <- function(NCBI_taxa_ids){
  
  index_chunks <- chunk_index_positions(1, length(NCBI_taxa_ids), by = 500)
  
  query_list <- purrr::map2(index_chunks$from,index_chunks$to, function(x,y){
    id_500 <- NCBI_taxa_ids[x:y] |>
      paste(collapse = ",") |>
      URLencode(reserved = TRUE)
    
    req <- httr2::request("https://api.ncbi.nlm.nih.gov/datasets/v2/taxonomy/taxon/") |>
      httr2::req_url_path_append(id_500) |>
      httr2::req_url_path_append("name_report") |>
      httr2::req_url_query(ranks = "NO_RANK") |>
      httr2::req_headers(Accept = "application/json") |>
      httr2::req_throttle(capacity = 5,fill_time_s = 1)
    
    return(req)
  })
  
}


name_report_queries <- build_ncbi_name_report_queries(NCBI_taxa_ids)

parallel_resp <- httr2::req_perform_parallel(name_report_queries,max_active = 5)

resp_list <- parallel_resp |> 
  httr2::resps_data(\(resp){httr2::resp_body_json(resp)})


taxa_no_rank_ids <- purrr::map(resp_list, function(x){
  # identifies total_count
  if(is.numeric(x)){
    return(-999)
  }
  
  out <- purrr::map(x, function(y){
    df <- data.frame(tax_id = y$query[[1]], errors = "")
    if("errors" %in% names(y)){
      df$errors <- y$errors[[1]]$reason
    }
    return(df)
  }) |>
    purrr::list_rbind()
  
  return(out)
  
}) |>
  purrr::keep(is.list) |>
  purrr::list_rbind()
  


not_recognized <- taxa_no_rank_ids |>
  dplyr::filter(errors != "") |>
  dplyr::pull(tax_id)

 
hash_ids_not_recognized<- virion_tax_table |>
  dplyr::filter(NCBITaxID %in% not_recognized) |>
  dplyr::pull(TaxHashID)


virion_unique |>
  dplyr::filter(VirusTaxHashID %in% hash_ids_not_recognized) |>
  dplyr::distinct(VirusOriginal,NCBIAccession,) |>
  View()


## good taxa ids

good_taxa_ids <- taxa_no_rank_ids |>
  dplyr::filter(errors == "") |>
  dplyr::pull(tax_id)

# get related ids at the species level

# curl -X GET "https://api.ncbi.nlm.nih.gov/datasets/v2/taxonomy/taxon/11978/related_ids?include_lineage=true&ranks=SPECIES" \
# -H "Accept: application/json" \


build_ncbi_related_id_queries <- function(NCBI_taxa_ids){
  
  query_list <- purrr::map(NCBI_taxa_ids, function(x){
    
    req <- httr2::request("https://api.ncbi.nlm.nih.gov/datasets/v2/taxonomy/taxon/") |>
      httr2::req_url_path_append(x) |>
      httr2::req_url_path_append("related_ids") |>
      httr2::req_url_query(include_lineage = "true",
                           ranks="SPECIES") |>
      httr2::req_headers(Accept = "application/json") |>
      httr2::req_throttle(capacity = 5,fill_time_s = 1)
    
    return(req)
  })
  
  return(query_list)
  
}

good_id_queries <- build_ncbi_related_id_queries(good_taxa_ids)

parallel_good_ids <- httr2::req_perform_parallel(good_id_queries,max_active = 5)

## start here tomorrow: replace no-rank 
resp_list_good_ids <- parallel_good_ids |> 
  httr2::resps_data(\(resp){httr2::resp_body_json(resp)})
