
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
"apply_for_loan":
{ Args: { "p_account": number,"p_amount": number,"p_debts": number,"p_income": number,"p_key": string,"p_months": number,"p_pin": string,"p_purpose": string }; Returns: Json
                           },
"approvals":
{ Args: { "p_before"?: number,"p_waiting": boolean }; Returns: Json
                           },
"ask_bank":
{ Args: { "p_transfer": number }; Returns: Json
                           },
"audit_log":
{ Args: { "p_before"?: number,"p_date"?: string,"p_kind"?: string,"p_staff"?: number }; Returns: Json
                           },
"bills":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"block_card":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"block_customer_card":
{ Args: { "p_blocked": boolean,"p_customer": number,"p_reason": string }; Returns: Json
                           },
"cancel_application":
{ Args: { "p_id": number }; Returns: Json
                           },
"cancel_schedule":
{ Args: { "p_id": number }; Returns: Json
                           },
"card":
{ Args: Record<PropertyKey, never>; Returns: Json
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
"clearing":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"close_day":
{ Args: { "p_to_month_end": boolean }; Returns: Json
                           },
"close_drawer":
{ Args: { "p_key": string,"p_notes": Json }; Returns: Json
                           },
"continue_closing":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"counter":
{ Args: { "p_amount": number,"p_key": string,"p_kind": string,"p_note"?: string,"p_number": string,"p_to_number": string }; Returns: Json
                           },
"create_demo_code":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"create_goal":
{ Args: { "p_key": string,"p_name": string,"p_target": number }; Returns: Json
                           },
"create_schedule":
{ Args: { "p_amount": number,"p_bank": string,"p_date": string,"p_from": number,"p_key": string,"p_kind": string,"p_note": string,"p_pin": string,"p_repeat": string,"p_to_number": string }; Returns: Json
                           },
"customer":
{ Args: { "p_id": number }; Returns: Json
                           },
"customer_activity":
{ Args: { "p_before_at"?: string,"p_before_id"?: string,"p_id": number }; Returns: Json
                           },
"daily_limit":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"day_closing":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"decide_case":
{ Args: { "p_action": string,"p_id": number,"p_note": string }; Returns: Json
                           },
"decide_request":
{ Args: { "p_approve": boolean,"p_id": number,"p_reason"?: string }; Returns: Json
                           },
"deposits":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"devices":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"disable_quick_unlock":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"enable_quick_unlock":
{ Args: { "p_pin": string }; Returns: Json
                           },
"financial_reports":
{ Args: { "p_date"?: string }; Returns: Json
                           },
"find_account":
{ Args: { "p_number": string }; Returns: Json
                           },
"find_recipient":
{ Args: { "p_bank"?: string,"p_number": string }; Returns: Json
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
"goals":
{ Args: Record<PropertyKey, never>; Returns: Json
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
"loan":
{ Args: { "p_id": number }; Returns: Json
                           },
"loan_application":
{ Args: { "p_id": number }; Returns: Json
                           },
"loan_book":
{ Args: { "p_before"?: number,"p_view"?: string }; Returns: Json
                           },
"loans":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"move_goal":
{ Args: { "p_account": number,"p_action": string,"p_amount": number,"p_goal": number,"p_key": string,"p_pin": string }; Returns: Json
                           },
"my_channel":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"my_qr":
{ Args: { "p_account": number,"p_amount"?: number }; Returns: Json
                           },
"new_identity":
{ Args: { "p_seed": number }; Returns: Json
                           },
"open_account":
{ Args: { "p_customer": number,"p_key": string,"p_product": string }; Returns: Json
                           },
"open_deposit":
{ Args: { "p_amount": number,"p_at_maturity": string,"p_from": number,"p_key": string,"p_months": number,"p_pin": string }; Returns: Json
                           },
"open_own_account":
{ Args: { "p_seed": number }; Returns: Json
                           },
"pay_bill":
{ Args: { "p_bill": number,"p_from": number,"p_key": string,"p_pin": string }; Returns: Json
                           },
"pay_loan":
{ Args: { "p_all": boolean,"p_from": number,"p_key": string,"p_loan": number,"p_pin": string,"p_total": number }; Returns: Json
                           },
"proof":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"proof_transfer":
{ Args: { "p_number": number,"p_run": number }; Returns: Json
                           },
"quick_unlock":
{ Args: { "p_key": string }; Returns: Json
                           },
"read_notifications":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"read_qr":
{ Args: { "p_text": string }; Returns: Json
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
{ Args: { "p_amount": number,"p_bank"?: string,"p_from": number,"p_key": string,"p_kind"?: string,"p_note": string,"p_pin": string,"p_to_number": string }; Returns: Json
                           },
"request_unfreeze":
{ Args: { "p_account": number,"p_key": string,"p_reason": string }; Returns: Json
                           },
"request_vault_transfer":
{ Args: { "p_amount": number,"p_direction": string,"p_key": string }; Returns: Json
                           },
"request_write_off":
{ Args: { "p_loan": number,"p_reason": string }; Returns: Json
                           },
"reset_pin":
{ Args: { "p_customer": number }; Returns: Json
                           },
"reset_sandbox":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"review_application":
{ Args: { "p_id": number,"p_note": string,"p_send": boolean }; Returns: Json
                           },
"review_count":
{ Args: { "p_notes": Json }; Returns: Json
                           },
"review_counter":
{ Args: { "p_amount": number,"p_kind": string,"p_number": string,"p_to_number": string }; Returns: Json
                           },
"review_deposit":
{ Args: { "p_amount": number,"p_from": number,"p_months": number }; Returns: Json
                           },
"review_loan":
{ Args: { "p_account": number,"p_amount": number,"p_debts": number,"p_income": number,"p_months": number }; Returns: Json
                           },
"review_schedule":
{ Args: { "p_amount": number,"p_bank": string,"p_date": string,"p_from": number,"p_kind": string,"p_repeat": string,"p_to_number": string }; Returns: Json
                           },
"review_transfer":
{ Args: { "p_amount": number,"p_bank"?: string,"p_from": number,"p_kind"?: string,"p_to_number": string }; Returns: Json
                           },
"run_schedules":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"scheduled_payments":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"schedules":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"search_customers":
{ Args: { "p_after"?: number,"p_search"?: string }; Returns: Json
                           },
"send_batch":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"session_state":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"set_card_limits":
{ Args: { "p_daily": number,"p_each": number,"p_pin": string }; Returns: Json
                           },
"set_daily_limit":
{ Args: { "p_limit": number,"p_pin": string }; Returns: Json
                           },
"set_deposit_end":
{ Args: { "p_at_maturity": string,"p_deposit": number }; Returns: Json
                           },
"settle_request":
{ Args: { "p_key": string }; Returns: Json
                           },
"settle_transfer":
{ Args: { "p_key": string }; Returns: Json
                           },
"simulate_incoming":
{ Args: { "p_amount": number,"p_key": string,"p_number": string }; Returns: Json
                           },
"simulate_loan":
{ Args: { "p_amount": number,"p_months": number }; Returns: Json
                           },
"simulate_new_device":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"slip":
{ Args: { "p_id": string }; Returns: Json
                           },
"spending":
{ Args: { "p_month"?: string }; Returns: Json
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
"statement":
{ Args: { "p_account": number,"p_month": string }; Returns: Json
                           },
"statement_months":
{ Args: { "p_account": number }; Returns: Json
                           },
"top_up":
{ Args: { "p_amount": number,"p_from": number,"p_key": string,"p_pin": string }; Returns: Json
                           },
"transfer_options":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"trial_balance":
{ Args: { "p_date"?: string }; Returns: Json
                           },
"try_purchase":
{ Args: { "p_key": string,"p_shop": string }; Returns: Json
                           },
"unblock_card":
{ Args: { "p_pin": string }; Returns: Json
                           },
"wake_account":
{ Args: { "p_account": number }; Returns: Json
                           },
"whoami":
{ Args: Record<PropertyKey, never>; Returns: {
              "is_anonymous": boolean,"user_id": string
            }[]
                           },
"withdraw_deposit":
{ Args: { "p_deposit": number,"p_key": string,"p_pin": string,"p_total": number }; Returns: Json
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
