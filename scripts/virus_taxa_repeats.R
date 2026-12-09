targets::tar_load(clo_formatted)
targets::tar_load(virion_tax_table)
targets::tar_load(virion_unique)

# clo_formatted$VirusTaxHashID
# 
# clo_virus_table |>
#   dplyr::filter(stringr::str_detect(Virus,"chik"))


virion_tax_table |>
  dplyr::filter(stringr::str_detect(ScientificName, "chik"))

virion_tax_table |>
  dplyr::filter(stringr::str_detect(ScientificName, "deng"))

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

build_ncbi_name_report_queries <- function(NCBI_taxa_ids, ranks){
  
  index_chunks <- chunk_index_positions(1, length(NCBI_taxa_ids), by = 500)
  
  query_list <- purrr::map2(index_chunks$from,index_chunks$to, function(x,y){
    id_500 <- NCBI_taxa_ids[x:y] |>
      paste(collapse = ",") |>
      URLencode(reserved = TRUE)
    
    req <- httr2::request("https://api.ncbi.nlm.nih.gov/datasets/v2/taxonomy/taxon/") |>
      httr2::req_url_path_append(id_500) |>
      httr2::req_url_path_append("name_report") |>
      httr2::req_url_query(ranks = ranks) |>
      httr2::req_headers(Accept = "application/json") |>
      httr2::req_throttle(capacity = 5,fill_time_s = 1)
    
    return(req)
  })
  
}


name_report_queries <- build_ncbi_name_report_queries(NCBI_taxa_ids,"NO_RANK")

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

# pull all ids

species_ids <- resp_list_good_ids |>
  purrr::list_flatten() |>
  as.character()

## get species names



# table that maps no rank ids to species ids

# 
# spp_name_report_queries <- build_ncbi_name_report_queries(NCBI_taxa_ids,"SPECIES")
# 
# spp_parallel_resp <- httr2::req_perform_parallel(spp_name_report_queries,max_active = 5)
# 
# spp_resp_list <- spp_parallel_resp |> 
#   httr2::resps_data(\(resp){httr2::resp_body_json(resp)})
# 
# 
# spp_taxa_id_list <- purrr::map(spp_resp_list, function(x){
#   # identifies total_count
#   if(is.numeric(x)){
#     return(-999)
#   }
#   
#   out <- purrr::map(x, function(y){
#     df <- data.frame(tax_id = y$query[[1]], errors = "")
#     if("errors" %in% names(y)){
#       df$errors <- y$errors[[1]]$reason
#     }
#     return(df)
#   }) |>
#     purrr::list_rbind()
#   
#   return(out)
#   
# }) |>
#   purrr::keep(is.list) |>
#   purrr::list_rbind()
# 


species_id_map <- data.frame(NCBITaxID = good_taxa_ids,NCBITaxID_species = species_ids)

virion_tax_table_spp <- dplyr::left_join(virion_tax_table,species_id_map,by = "NCBITaxID") |>
  dplyr::mutate(NCBITaxID = dplyr::coalesce(NCBITaxID_species, NCBITaxID)) |>
  dplyr::select(-NCBITaxID_species) 
  

# standardize names for ICTV Ratified names  
spp_names <- virion_tax_table_spp |>
  dplyr::filter(ICTVRatified == TRUE) |> # get only names ratified by ICTV
  dplyr::distinct(NCBITaxID, ScientificName) |> # get unique id name pairs 
  dplyr::rename("ICTV_NAME" = ScientificName) |>
  dplyr::mutate(ICTV_forced = TRUE)

taxa_table_spp_ictv <- dplyr::left_join(virion_tax_table_spp, spp_names, "NCBITaxID") |>
  dplyr::mutate(ScientificName = dplyr::coalesce(ICTV_NAME, ScientificName)) |>
  dplyr::mutate(ICTVRatified = dplyr::coalesce(ICTV_forced, ICTVRatified)) |>
  dplyr::select(-ICTV_NAME,-ICTV_forced)

### blanks!!

taxa_table_spp_ictv |>
  dplyr::filter(nchar(ScientificName)< 3) |> View()

virion_tax_table  |>
  dplyr::filter(nchar(ScientificName)< 3) |> View()

virion_unique |>
  dplyr::filter(VirusTaxHashID == "396f1837bdc228159d12c551d5a704ed") |>
  dplyr::filter(DatabaseVersion == "Stephens et al. 2017 Ecology")

clo_formatted |>
  dplyr::filter(AssocID == 162542) |> View()

clo |>
  dplyr::filter(AssocID == 162542) |> View()

clo_virus_vec
clo_virus_table

# welp! 
"396f1837bdc228159d12c551d5a704ed"%in%clo_formatted$VirusTaxHashID

"396f1837bdc228159d12c551d5a704ed"%in%clo_formatted_no_phage$VirusTaxHashID

# no blanks
clo_formatted_no_phage |>
  dplyr::filter(AssocID == 162542) |> View()

"396f1837bdc228159d12c551d5a704ed"%in%clo_formatted_no_tax$VirusTaxHashID

# no blanks
clo_formatted_ictv |>
  dplyr::filter(AssocID == 162542) |> View()


# look at original clover data
# everyone has a pathogen original value
clo |>
  dplyr::filter(rlang::is_empty(PathogenOriginal))

clo |>
  dplyr::filter(PathogenOriginal == "")


clo |>
  dplyr::filter(is.na(PathogenOriginal))


clo_formatted_no_db |>
  dplyr::filter(rlang::is_empty(VirusOriginal))

clo_formatted_no_db |>
  dplyr::filter((VirusOriginal) == "")

clo_hosts_clean  |>
  dplyr::filter(is.na(PathogenOriginal))

clo_hosts_clean  |>
  dplyr::filter(PathogenOriginal == "")


clo_virus_clean  |>
  dplyr::filter(is.na(VirusOriginal))

clo_hosts_clean  |>
  dplyr::filter(PathogenOriginal == "")

any(is.na(clo$Pathogen))

any(is.na(clo_virus_vec))



clo |>
  dplyr::mutate(Pathogen_complete = dplyr::coalesce(Pathogen, PathogenOriginal)) |>
  dplyr::pull(Pathogen) |>
  unique() |>
  sort() |>
  is.na() |>
  any()


targets::tar_make(clo_host_vec)

any(is.na(clo_host_vec))


clo |>
  dplyr::mutate(Pathogen_complete = dplyr::coalesce(Pathogen, PathogenOriginal)) |>
  dplyr::pull(Pathogen) |>
  unique() |>
  sort(na.last = FALSE)

