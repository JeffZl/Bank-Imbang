
export type Json = string | number | boolean | null | { [key: string]: Json | undefined } | Json[]

export type Database = {
  
  "api": {
          Tables: {
            [_ in never]: never
          }
          Views: {
            [_ in never]: never
          }
          Functions: {
            "activity":
{ Args: { "p_account"?: number,"p_before_at"?: string,"p_before_id"?: string,"p_direction"?: string,"p_search"?: string }; Returns: Json
                           },
"approvals":
{ Args: { "p_before"?: number,"p_waiting": boolean }; Returns: Json
                           },
"audit_log":
{ Args: { "p_before"?: number,"p_date"?: string,"p_kind"?: string,"p_staff"?: number }; Returns: Json
                           },
"cash":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"change_pin":
{ Args: { "p_new": string,"p_old": string }; Returns: Json
                           },
"check_books":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"check_pin":
{ Args: { "p_pin": string }; Returns: Json
                           },
"choose_person":
{ Args: { "p_id": number,"p_kind": string }; Returns: Json
                           },
"close_drawer":
{ Args: { "p_key": string,"p_notes": Json }; Returns: Json
                           },
"counter":
{ Args: { "p_amount": number,"p_key": string,"p_kind": string,"p_note"?: string,"p_number": string,"p_to_number": string }; Returns: Json
                           },
"create_demo_code":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"customer":
{ Args: { "p_id": number }; Returns: Json
                           },
"customer_activity":
{ Args: { "p_before_at"?: string,"p_before_id"?: string,"p_id": number }; Returns: Json
                           },
"decide_case":
{ Args: { "p_action": string,"p_id": number,"p_note": string }; Returns: Json
                           },
"decide_request":
{ Args: { "p_approve": boolean,"p_id": number,"p_reason"?: string }; Returns: Json
                           },
"devices":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"find_account":
{ Args: { "p_number": string }; Returns: Json
                           },
"find_recipient":
{ Args: { "p_number": string }; Returns: Json
                           },
"finish_proof":
{ Args: { "p_run": number }; Returns: Json
                           },
"fraud_cases":
{ Args: { "p_before"?: number,"p_open": boolean }; Returns: Json
                           },
"freeze_account":
{ Args: { "p_account": number,"p_note": string }; Returns: Json
                           },
"home":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"join_sandbox":
{ Args: { "p_demo_code": string }; Returns: Json
                           },
"journal":
{ Args: { "p_id": string }; Returns: Json
                           },
"journals":
{ Args: { "p_before"?: number,"p_date"?: string,"p_kind"?: string,"p_search"?: string }; Returns: Json
                           },
"ledger_entries":
{ Args: { "p_account": string,"p_before"?: number }; Returns: Json
                           },
"my_channel":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"new_identity":
{ Args: { "p_seed": number }; Returns: Json
                           },
"open_account":
{ Args: { "p_customer": number,"p_key": string,"p_product": string }; Returns: Json
                           },
"open_own_account":
{ Args: { "p_seed": number }; Returns: Json
                           },
"proof":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"proof_transfer":
{ Args: { "p_number": number,"p_run": number }; Returns: Json
                           },
"read_notifications":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"register_customer":
{ Args: { "p_product": string,"p_seed": number }; Returns: Json
                           },
"remove_device":
{ Args: { "p_id": number }; Returns: Json
                           },
"remove_recipient":
{ Args: { "p_id": number }; Returns: Json
                           },
"request_closing":
{ Args: { "p_account": number,"p_key": string,"p_reason": string }; Returns: Json
                           },
"request_reversal":
{ Args: { "p_journal": number,"p_key": string,"p_reason": string }; Returns: Json
                           },
"request_transfer":
{ Args: { "p_amount": number,"p_from": number,"p_key": string,"p_note": string,"p_pin": string,"p_to_number": string }; Returns: Json
                           },
"request_unfreeze":
{ Args: { "p_account": number,"p_key": string,"p_reason": string }; Returns: Json
                           },
"request_vault_transfer":
{ Args: { "p_amount": number,"p_direction": string,"p_key": string }; Returns: Json
                           },
"reset_pin":
{ Args: { "p_customer": number }; Returns: Json
                           },
"reset_sandbox":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"review_count":
{ Args: { "p_notes": Json }; Returns: Json
                           },
"review_counter":
{ Args: { "p_amount": number,"p_kind": string,"p_number": string,"p_to_number": string }; Returns: Json
                           },
"review_transfer":
{ Args: { "p_amount": number,"p_from": number,"p_to_number": string }; Returns: Json
                           },
"search_customers":
{ Args: { "p_after"?: number,"p_search"?: string }; Returns: Json
                           },
"session_state":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"settle_request":
{ Args: { "p_key": string }; Returns: Json
                           },
"settle_transfer":
{ Args: { "p_key": string }; Returns: Json
                           },
"simulate_new_device":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"slip":
{ Args: { "p_id": string }; Returns: Json
                           },
"staff_home":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"start_proof":
{ Args: { "p_kind": string }; Returns: Json
                           },
"start_sandbox":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"transfer_options":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"trial_balance":
{ Args: { "p_date"?: string }; Returns: Json
                           },
"whoami":
{ Args: Record<PropertyKey, never>; Returns: {
              "is_anonymous": boolean,"user_id": string
            }[]
                           }
          }
          Enums: {
            [_ in never]: never
          }
          CompositeTypes: {
            [_ in never]: never
          }
        }
}

type DatabaseWithoutInternals = Omit<Database, '__InternalSupabase'>

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "api">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
  ? (DefaultSchema["Tables"] & DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
      Row: infer R
    }
    ? R
    : never
  : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
  ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
      Insert: infer I
    }
    ? I
    : never
  : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
  ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
      Update: infer U
    }
    ? U
    : never
  : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never = never
> = DefaultSchemaEnumNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
  ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
  : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never = never
> = PublicCompositeTypeNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
  ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
  : never

export const Constants = {
  "api": {
          Enums: {
            
          }
        }
} as const
