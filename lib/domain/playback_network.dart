/// The default path is a quality hint, never proof of a carrier entitlement.
enum PlaybackNetwork {
  wifi('Wi-Fi'),
  meteredWifi('Wi-Fi（按流量计费）'),
  wired('有线网络'),
  mobile('移动数据'),
  mobileVpn('移动数据（VPN）'),
  vpn('VPN（底层网络未确认）'),
  unknown('网络类型未确认'),
  offline('未连接');

  const PlaybackNetwork(this.label);
  final String label;

  bool get isMobileData => this == mobile || this == mobileVpn;

  bool get useMobileQuality => switch (this) {
    wifi || meteredWifi || wired => false,
    _ => true,
  };
}
