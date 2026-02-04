;; Water Quality Oracle Network
;; A decentralized oracle network for environmental water quality monitoring

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-sensor-not-found (err u101))
(define-constant err-sensor-already-registered (err u102))
(define-constant err-sensor-not-active (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-reading (err u105))
(define-constant err-validator-not-found (err u106))
(define-constant err-already-validated (err u107))
(define-constant err-alert-not-found (err u108))
(define-constant err-invalid-parameters (err u109))
(define-constant err-sensor-deactivated (err u110))

;; Safety thresholds
(define-constant min-ph u0)
(define-constant max-ph u1400) ;; pH * 100 for precision
(define-constant min-dissolved-oxygen u0)
(define-constant max-dissolved-oxygen u2000) ;; mg/L * 100
(define-constant max-turbidity u500) ;; NTU * 10
(define-constant min-temperature u0)
(define-constant max-temperature u5000) ;; Celsius * 100
(define-constant max-tds u500000) ;; mg/L total dissolved solids

;; Data Variables
(define-data-var sensor-count uint u0)
(define-data-var reading-count uint u0)
(define-data-var alert-count uint u0)
(define-data-var validator-count uint u0)

;; Sensor registration data
(define-map sensors
  { sensor-id: uint }
  {
    operator: principal,
    location-lat: int,
    location-lon: int,
    is-active: bool,
    registration-block: uint,
    total-readings: uint,
    reliability-score: uint,
    last-calibration-block: uint
  }
)

;; Sensor operator lookup
(define-map sensor-operators
  { operator: principal }
  { sensor-ids: (list 50 uint) }
)

;; Water quality readings
(define-map water-readings
  { reading-id: uint }
  {
    sensor-id: uint,
    block-height: uint,
    ph-level: uint,
    dissolved-oxygen: uint,
    turbidity: uint,
    temperature: uint,
    total-dissolved-solids: uint,
    nitrate-level: uint,
    phosphate-level: uint,
    heavy-metal-detected: bool,
    is-validated: bool,
    validation-count: uint,
    flags-raised: uint
  }
)

;; Sensor reading history
(define-map sensor-reading-history
  { sensor-id: uint }
  { reading-ids: (list 100 uint) }
)

;; Alert registry
(define-map alerts
  { alert-id: uint }
  {
    reading-id: uint,
    sensor-id: uint,
    alert-type: (string-ascii 50),
    severity: uint,
    created-at-block: uint,
    is-resolved: bool,
    resolved-at-block: uint,
    resolver: (optional principal)
  }
)

;; Validator registry
(define-map validators
  { validator-address: principal }
  {
    is-active: bool,
    validations-performed: uint,
    registration-block: uint
  }
)

;; Reading validations
(define-map reading-validations
  { reading-id: uint, validator: principal }
  {
    is-valid: bool,
    validation-block: uint,
    notes: (string-ascii 256)
  }
)

;; Safety threshold overrides (for different water types)
(define-map location-thresholds
  { location-lat: int, location-lon: int }
  {
    custom-max-ph: uint,
    custom-min-ph: uint,
    custom-min-do: uint,
    override-active: bool
  }
)

;; Read-only functions

(define-read-only (get-sensor (sensor-id uint))
  (map-get? sensors { sensor-id: sensor-id })
)

(define-read-only (get-reading (reading-id uint))
  (map-get? water-readings { reading-id: reading-id })
)

(define-read-only (get-alert (alert-id uint))
  (map-get? alerts { alert-id: alert-id })
)

(define-read-only (get-validator (validator-address principal))
  (map-get? validators { validator-address: validator-address })
)

(define-read-only (get-sensor-count)
  (ok (var-get sensor-count))
)

(define-read-only (get-reading-count)
  (ok (var-get reading-count))
)

(define-read-only (get-alert-count)
  (ok (var-get alert-count))
)

(define-read-only (is-sensor-active (sensor-id uint))
  (match (map-get? sensors { sensor-id: sensor-id })
    sensor (ok (get is-active sensor))
    err-sensor-not-found
  )
)

(define-read-only (get-sensor-reliability (sensor-id uint))
  (match (map-get? sensors { sensor-id: sensor-id })
    sensor (ok (get reliability-score sensor))
    err-sensor-not-found
  )
)

(define-read-only (get-operator-sensors (operator principal))
  (map-get? sensor-operators { operator: operator })
)

(define-read-only (get-sensor-reading-history (sensor-id uint))
  (map-get? sensor-reading-history { sensor-id: sensor-id })
)

(define-read-only (check-reading-safety (ph uint) (do uint) (turb uint) (temp uint))
  (ok {
    ph-safe: (and (>= ph min-ph) (<= ph max-ph)),
    do-safe: (and (>= do min-dissolved-oxygen) (<= do max-dissolved-oxygen)),
    turbidity-safe: (<= turb max-turbidity),
    temperature-safe: (and (>= temp min-temperature) (<= temp max-temperature)),
    overall-safe: (and 
      (and (>= ph min-ph) (<= ph max-ph))
      (and (>= do min-dissolved-oxygen) (<= do max-dissolved-oxygen))
      (<= turb max-turbidity)
      (and (>= temp min-temperature) (<= temp max-temperature))
    )
  })
)

;; Public functions

(define-public (register-sensor (location-lat int) (location-lon int))
  (let
    (
      (new-sensor-id (+ (var-get sensor-count) u1))
      (current-sensors (default-to { sensor-ids: (list) } 
        (map-get? sensor-operators { operator: tx-sender })))
    )
    (asserts! (is-none (index-of (get sensor-ids current-sensors) new-sensor-id)) 
      err-sensor-already-registered)
    
    (map-set sensors
      { sensor-id: new-sensor-id }
      {
        operator: tx-sender,
        location-lat: location-lat,
        location-lon: location-lon,
        is-active: true,
        registration-block: stacks-block-height,
        total-readings: u0,
        reliability-score: u100,
        last-calibration-block: stacks-block-height
      }
    )
    
    (map-set sensor-operators
      { operator: tx-sender }
      { sensor-ids: (unwrap-panic (as-max-len? 
          (append (get sensor-ids current-sensors) new-sensor-id) u50)) }
    )
    
    (var-set sensor-count new-sensor-id)
    (ok new-sensor-id)
  )
)

(define-public (submit-reading 
  (sensor-id uint)
  (ph-level uint)
  (dissolved-oxygen uint)
  (turbidity uint)
  (temperature uint)
  (total-dissolved-solids uint)
  (nitrate-level uint)
  (phosphate-level uint)
  (heavy-metal-detected bool)
)
  (let
    (
      (sensor (unwrap! (map-get? sensors { sensor-id: sensor-id }) err-sensor-not-found))
      (new-reading-id (+ (var-get reading-count) u1))
      (current-history (default-to { reading-ids: (list) }
        (map-get? sensor-reading-history { sensor-id: sensor-id })))
    )
    (asserts! (is-eq (get operator sensor) tx-sender) err-unauthorized)
    (asserts! (get is-active sensor) err-sensor-deactivated)
    
    ;; Validate reading parameters
    (asserts! (and (>= ph-level min-ph) (<= ph-level max-ph)) err-invalid-reading)
    (asserts! (<= dissolved-oxygen max-dissolved-oxygen) err-invalid-reading)
    (asserts! (<= turbidity max-turbidity) err-invalid-reading)
    (asserts! (and (>= temperature min-temperature) (<= temperature max-temperature)) 
      err-invalid-reading)
    
    ;; Store the reading
    (map-set water-readings
      { reading-id: new-reading-id }
      {
        sensor-id: sensor-id,
        block-height: stacks-block-height,
        ph-level: ph-level,
        dissolved-oxygen: dissolved-oxygen,
        turbidity: turbidity,
        temperature: temperature,
        total-dissolved-solids: total-dissolved-solids,
        nitrate-level: nitrate-level,
        phosphate-level: phosphate-level,
        heavy-metal-detected: heavy-metal-detected,
        is-validated: false,
        validation-count: u0,
        flags-raised: u0
      }
    )
    
    ;; Update sensor statistics
    (map-set sensors
      { sensor-id: sensor-id }
      (merge sensor { total-readings: (+ (get total-readings sensor) u1) })
    )
    
    ;; Update reading history
    (map-set sensor-reading-history
      { sensor-id: sensor-id }
      { reading-ids: (unwrap-panic (as-max-len? 
          (append (get reading-ids current-history) new-reading-id) u100)) }
    )
    
    (var-set reading-count new-reading-id)
    
    ;; Check for automatic alerts
    (unwrap-panic (check-and-create-alert new-reading-id sensor-id ph-level dissolved-oxygen 
      turbidity temperature heavy-metal-detected))
    
    (ok new-reading-id)
  )
)

(define-private (check-and-create-alert 
  (reading-id uint)
  (sensor-id uint)
  (ph uint)
  (do uint)
  (turb uint)
  (temp uint)
  (heavy-metals bool)
)
  (let
    (
      (new-alert-id (+ (var-get alert-count) u1))
    )
    (if (or
          (or (< ph u650) (> ph u850)) ;; pH outside 6.5-8.5
          (or (< do u500) heavy-metals) ;; Low DO or heavy metals
        )
      (begin
        (map-set alerts
          { alert-id: new-alert-id }
          {
            reading-id: reading-id,
            sensor-id: sensor-id,
            alert-type: (if heavy-metals "heavy-metal-contamination" "parameter-threshold-breach"),
            severity: (if heavy-metals u3 u2),
            created-at-block: stacks-block-height,
            is-resolved: false,
            resolved-at-block: u0,
            resolver: none
          }
        )
        (var-set alert-count new-alert-id)
        (ok true)
      )
      (ok false)
    )
  )
)

(define-public (register-validator)
  (begin
    (asserts! (is-none (map-get? validators { validator-address: tx-sender })) 
      err-unauthorized)
    
    (map-set validators
      { validator-address: tx-sender }
      {
        is-active: true,
        validations-performed: u0,
        registration-block: stacks-block-height
      }
    )
    
    (var-set validator-count (+ (var-get validator-count) u1))
    (ok true)
  )
)

(define-public (validate-reading (reading-id uint) (is-valid bool) (notes (string-ascii 256)))
  (let
    (
      (reading (unwrap! (map-get? water-readings { reading-id: reading-id }) 
        err-invalid-reading))
      (validator (unwrap! (map-get? validators { validator-address: tx-sender }) 
        err-validator-not-found))
    )
    (asserts! (get is-active validator) err-unauthorized)
    (asserts! (is-none (map-get? reading-validations 
      { reading-id: reading-id, validator: tx-sender })) err-already-validated)
    
    ;; Record validation
    (map-set reading-validations
      { reading-id: reading-id, validator: tx-sender }
      {
        is-valid: is-valid,
        validation-block: stacks-block-height,
        notes: notes
      }
    )
    
    ;; Update reading validation count
    (map-set water-readings
      { reading-id: reading-id }
      (merge reading {
        validation-count: (+ (get validation-count reading) u1),
        flags-raised: (if is-valid (get flags-raised reading) 
          (+ (get flags-raised reading) u1)),
        is-validated: (>= (+ (get validation-count reading) u1) u3)
      })
    )
    
    ;; Update validator statistics
    (map-set validators
      { validator-address: tx-sender }
      (merge validator {
        validations-performed: (+ (get validations-performed validator) u1)
      })
    )
    
    (ok true)
  )
)

(define-public (deactivate-sensor (sensor-id uint))
  (let
    (
      (sensor (unwrap! (map-get? sensors { sensor-id: sensor-id }) err-sensor-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) 
      (is-eq tx-sender (get operator sensor))) err-unauthorized)
    
    (map-set sensors
      { sensor-id: sensor-id }
      (merge sensor { is-active: false })
    )
    
    (ok true)
  )
)

(define-public (reactivate-sensor (sensor-id uint))
  (let
    (
      (sensor (unwrap! (map-get? sensors { sensor-id: sensor-id }) err-sensor-not-found))
    )
    (asserts! (is-eq tx-sender (get operator sensor)) err-unauthorized)
    
    (map-set sensors
      { sensor-id: sensor-id }
      (merge sensor { is-active: true, last-calibration-block: stacks-block-height })
    )
    
    (ok true)
  )
)

(define-public (resolve-alert (alert-id uint))
  (let
    (
      (alert (unwrap! (map-get? alerts { alert-id: alert-id }) err-alert-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner)
      (is-some (map-get? validators { validator-address: tx-sender }))) 
      err-unauthorized)
    (asserts! (not (get is-resolved alert)) err-alert-not-found)
    
    (map-set alerts
      { alert-id: alert-id }
      (merge alert {
        is-resolved: true,
        resolved-at-block: stacks-block-height,
        resolver: (some tx-sender)
      })
    )
    
    (ok true)
  )
)

(define-public (update-sensor-reliability (sensor-id uint) (new-score uint))
  (let
    (
      (sensor (unwrap! (map-get? sensors { sensor-id: sensor-id }) err-sensor-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-score u100) err-invalid-parameters)
    
    (map-set sensors
      { sensor-id: sensor-id }
      (merge sensor { reliability-score: new-score })
    )
    
    (ok true)
  )
)

(define-public (set-location-thresholds 
  (location-lat int)
  (location-lon int)
  (custom-max-ph uint)
  (custom-min-ph uint)
  (custom-min-do uint)
)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (>= custom-max-ph custom-min-ph) 
      (>= custom-min-do min-dissolved-oxygen)) err-invalid-parameters)
    
    (map-set location-thresholds
      { location-lat: location-lat, location-lon: location-lon }
      {
        custom-max-ph: custom-max-ph,
        custom-min-ph: custom-min-ph,
        custom-min-do: custom-min-do,
        override-active: true
      }
    )
    
    (ok true)
  )
)

(define-public (deactivate-validator (validator-address principal))
  (let
    (
      (validator (unwrap! (map-get? validators { validator-address: validator-address }) 
        err-validator-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set validators
      { validator-address: validator-address }
      (merge validator { is-active: false })
    )
    
    (ok true)
  )
)

;; title: water-quality-oracle
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

